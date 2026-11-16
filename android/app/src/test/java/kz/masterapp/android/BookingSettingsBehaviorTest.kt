package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kz.masterapp.android.features.bookingsettings.ApiBookingSettingsRepository
import kz.masterapp.core.*
import okhttp3.mockwebserver.*
import org.junit.*
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * Pins what the Booking settings module does through the real session coordinator, the real
 * store and repository, and a mock server: request order, the retry when a save overtakes a read,
 * the switches' one-field saves, custom services, callbacks, the busy lock and the sign-out races.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BookingSettingsBehaviorTest {
    /** Holds the next request of one kind after it arrives, until released. */
    private class Gate {
        @Volatile var armed = false
        val held = CountDownLatch(1)
        val release = CountDownLatch(1)
        fun pass() {
            if (!armed) return
            armed = false
            held.countDown()
            check(release.await(10, TimeUnit.SECONDS))
        }
    }

    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private val master = Master("master", "+77000000001", true)
    @Volatile private var page: BookingPage? = BookingPage("slug", enabled = false)
    @Volatile private var monthDone = 7
    @Volatile private var services = listOf(CustomService("s1", "Old"), CustomService("s2", "Other"))
    @Volatile private var putAnswer = BookingPage("decoy", enabled = true, autoConfirm = true, clientsOnly = true)
    @Volatile private var createId = "created"
    @Volatile private var readStatus: Int? = null
    @Volatile private var putStatus: Int? = null
    @Volatile private var deleteStatus = 200
    private val readGate = Gate()
    private val putGate = Gate()
    private val postGate = Gate()
    private val deleteGate = Gate()
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The last body per "METHOD /path". */
    private val bodies = ConcurrentHashMap<String, String>()

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val url = request.requestUrl!!
                val key = "${request.method} ${url.encodedPath}"
                calls.add(key)
                bodies[key] = request.body.readUtf8()
                val body = when {
                    key == "GET /v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
                    key == "GET /v1/marked-days" -> "{\"days\":[]}"
                    key == "GET /v1/booking-requests" -> "{\"items\":[]}"
                    key == "PUT /v1/clients/c/block" || key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    key == "GET /v1/booking-page" -> {
                        readStatus?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        val snapshot = wireJson.encodeToString(BookingPageView(page, monthDone))
                        readGate.pass()
                        snapshot
                    }
                    key == "PUT /v1/booking-page" -> {
                        putGate.pass()
                        putStatus?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        val setting = wireJson.decodeFromString<PageSetting>(bodies[key]!!)
                        page = page?.let { it.copy(enabled = setting.enabled ?: it.enabled, autoConfirm = setting.autoConfirm ?: it.autoConfirm, clientsOnly = setting.clientsOnly ?: it.clientsOnly) }
                        wireJson.encodeToString(putAnswer)
                    }
                    key == "GET /v1/custom-services" -> wireJson.encodeToString(CustomServicePage(services))
                    key == "POST /v1/custom-services" -> {
                        postGate.pass()
                        val name = wireJson.parseToJsonElement(bodies[key]!!).jsonObject["name"]!!.jsonPrimitive.content
                        val created = CustomService(createId, name)
                        services = services.filterNot { it.id == created.id } + created
                        return MockResponse().setResponseCode(201).setBody(wireJson.encodeToString(created))
                    }
                    request.method == "DELETE" && url.encodedPathSegments.getOrNull(1) == "custom-services" -> {
                        deleteGate.pass()
                        if (deleteStatus != 200) return MockResponse().setResponseCode(deleteStatus).setBody("{\"message\":\"Failed\"}")
                        services = services.filterNot { it.id == url.encodedPathSegments[2] }
                        "{\"ok\":true}"
                    }
                    else -> error("Unexpected request $key")
                }
                return MockResponse().setBody(body)
            }
        }
        server.start()
        val endpoint = server.url("/v1").toString()
        val sessions = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), sessions, endpoint)
        store.put("app", app)
        startupLoaded()
        calls.clear()
    }

    @After fun teardown() {
        listOf(readGate, putGate, postGate, deleteGate).forEach { it.release.countDown() }
        store.clear(); server.shutdown()
    }

    /**
     * Waits until the first load is over: Home is applied and the booking-requests read has returned, not
     * only reached the server. A read still in flight when the test starts a write would read again.
     */
    private fun startupLoaded() {
        until { session.workspace != null && !session.refreshing && calls.contains("GET /v1/booking-requests") }
        val requests = dependencies.bookingRequests.load()
        until { requests?.isCompleted != false }
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            // Moves the paused clock too, so a delay() in a waiting read (readCurrent polls every 25 ms) can fire.
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${session.error?.message}")
    }

    /** Lets waiting reads poll a few times, to show that nothing is sent. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private fun loadAll() {
        val pageJob = dependencies.bookingSettings.loadPage()!!
        val servicesJob = dependencies.bookingSettings.loadCustomServices()!!
        until { pageJob.isCompleted && servicesJob.isCompleted }
        calls.clear()
    }

    private fun pageCalls() = calls.filter { it.endsWith("/v1/booking-page") }
    private fun reloaded() = until { !session.busy && calls.contains("GET /v1/booking-requests") }
    private fun sentBody(key: String) = wireJson.parseToJsonElement(bodies[key]!!).jsonObject
    private fun ids() = dependencies.bookingSettings.customServices.map { it.id }

    /** What any request answered with 401 does: the session is gone and the master is signed out. */
    private fun expireSession() {
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
    }

    // Reads

    @Test fun aLoadSendsOnlyTheGetAndAppliesThePageAndMonthDone() {
        page = BookingPage("slug", enabled = true, autoConfirm = true)
        val job = dependencies.bookingSettings.loadPage()!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/booking-page"), calls.toList())
        Assert.assertEquals(BookingPage("slug", enabled = true, autoConfirm = true), dependencies.bookingSettings.page)
        Assert.assertEquals(7, dependencies.bookings.monthDone)
        Assert.assertTrue(dependencies.bookingSettings.pageLoaded)
        Assert.assertFalse(dependencies.bookingSettings.servicesLoaded)
    }

    @Test fun aServicesLoadSendsOnlyTheGetAndMarksThemLoaded() {
        val job = dependencies.bookingSettings.loadCustomServices()!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/custom-services"), calls.toList())
        Assert.assertEquals(listOf("s1", "s2"), ids())
        Assert.assertTrue(dependencies.bookingSettings.servicesLoaded)
    }

    @Test fun aSaveThatOvertakesARunningLoadMakesItSendAgainAndTheSecondAnswerWins() {
        readGate.armed = true
        val job = dependencies.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        dependencies.bookingSettings.setAutoConfirm(true)
        until { !session.busy && calls.contains("PUT /v1/booking-page") }
        readGate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/booking-page", "PUT /v1/booking-page", "GET /v1/booking-page"), pageCalls())
        Assert.assertEquals(true, dependencies.bookingSettings.page?.autoConfirm)
        Assert.assertNull(session.error)
    }

    @Test fun aLoadStartedDuringASaveIsSentOnlyAfterTheSaveCompletes() {
        putGate.armed = true
        dependencies.bookingSettings.setClientsOnly(true)
        until { putGate.held.count == 0L }
        val job = dependencies.bookingSettings.loadPage()!!
        settle()
        Assert.assertEquals(listOf("PUT /v1/booking-page"), pageCalls())
        putGate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/booking-page"), pageCalls())
        Assert.assertEquals(true, dependencies.bookingSettings.page?.clientsOnly)
    }

    @Test fun aNewerLoadDropsTheOlderAnswerWithoutARetry() {
        page = BookingPage("old")
        readGate.armed = true
        val first = dependencies.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        page = BookingPage("new")
        val second = dependencies.bookingSettings.loadPage()!!
        until { second.isCompleted }
        readGate.release.countDown()
        until { first.isCompleted }
        Assert.assertEquals(2, pageCalls().size)
        Assert.assertEquals("new", dependencies.bookingSettings.page?.slug)
        Assert.assertNull(session.error)
    }

    @Test fun aFailedLoadKeepsTheDataAndShowsTheError() {
        loadAll()
        readStatus = 500
        val job = dependencies.bookingSettings.loadPage()!!
        until { job.isCompleted }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals("slug", dependencies.bookingSettings.page?.slug)
        Assert.assertEquals(7, dependencies.bookings.monthDone)
    }

    // Switches

    @Test fun eachSwitchSendsItsOneFieldThenReloadsInOrder() {
        loadAll()
        val switches = listOf<Pair<(Boolean) -> Unit, String>>(
            dependencies.bookingSettings::setEnabled to "enabled", dependencies.bookingSettings::setAutoConfirm to "autoConfirm", dependencies.bookingSettings::setClientsOnly to "clientsOnly")
        for ((setter, field) in switches) {
            calls.clear()
            setter(true)
            reloaded()
            Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-page", "GET /v1/custom-services", "GET /v1/booking-requests"), calls.toList())
            Assert.assertEquals(buildJsonObject { put(field, true) }, sentBody("PUT /v1/booking-page"))
            Assert.assertNull(session.banner)
        }
        Assert.assertEquals(BookingPage("slug", enabled = true, autoConfirm = true, clientsOnly = true), dependencies.bookingSettings.page)
    }

    @Test fun theAnswerOfTheSaveIsIgnoredAndTheReloadDecides() {
        loadAll()
        dependencies.bookingSettings.setAutoConfirm(true)
        reloaded()
        Assert.assertEquals(BookingPage("slug", autoConfirm = true), dependencies.bookingSettings.page)
        Assert.assertNotEquals("decoy", dependencies.bookingSettings.page?.slug)
    }

    @Test fun aSaveBeforeThePageWasLoadedLeavesItEmptyAndDoesNotReadIt() {
        dependencies.bookingSettings.setEnabled(true)
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertNull(dependencies.bookingSettings.page)
        Assert.assertFalse(dependencies.bookingSettings.pageLoaded)
    }

    @Test fun aFailedSaveShowsTheErrorWithoutReloadAndChangesNothing() {
        loadAll()
        putStatus = 500
        dependencies.bookingSettings.setAutoConfirm(true)
        until { session.error != null && !session.busy }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("PUT /v1/booking-page"), calls.toList())
        Assert.assertEquals(false, dependencies.bookingSettings.page?.autoConfirm)
        Assert.assertNull(session.banner)
    }

    @Test fun aSaveStartedWhileAnotherRunsIsIgnored() {
        putGate.armed = true
        dependencies.bookingSettings.setEnabled(true)
        until { putGate.held.count == 0L }
        Assert.assertTrue(session.busy)
        dependencies.bookingSettings.setClientsOnly(true)
        putGate.release.countDown()
        reloaded()
        Assert.assertEquals(1, calls.count { it == "PUT /v1/booking-page" })
        Assert.assertEquals(buildJsonObject { put("enabled", true) }, sentBody("PUT /v1/booking-page"))
    }

    // Custom services

    @Test fun addingTrimsTheNameAppendsTheAnswerReplacesTheSameIdAndSendsNoReload() {
        loadAll()
        createId = "s1"
        var added: CustomService? = null
        dependencies.bookingSettings.addCustomService("  Nails  ") { added = it }
        until { added != null && !session.busy }
        Assert.assertEquals(listOf("POST /v1/custom-services"), calls.toList())
        // `Api.create` adds a `requestId` to every POST; only the name is the caller's.
        Assert.assertEquals(setOf("name", "requestId"), sentBody("POST /v1/custom-services").keys)
        Assert.assertEquals("Nails", sentBody("POST /v1/custom-services")["name"]!!.jsonPrimitive.content)
        Assert.assertEquals(CustomService("s1", "Nails"), added)
        Assert.assertEquals(listOf("s2", "s1"), ids())
        Assert.assertEquals("Nails", dependencies.bookingSettings.customServices.last().name)
        Assert.assertNull(session.banner)
    }

    @Test fun deletingRemovesTheEntryAndSendsNoReload() {
        loadAll()
        dependencies.bookingSettings.deleteCustomService("s1")
        until { !session.busy && ids() == listOf("s2") }
        Assert.assertEquals(listOf("DELETE /v1/custom-services/s1"), calls.toList())
        Assert.assertNull(session.error)
    }

    @Test fun deletingWithANotFoundAnswerStillRemovesTheEntry() {
        loadAll()
        deleteStatus = 404
        dependencies.bookingSettings.deleteCustomService("s1")
        until { !session.busy && ids() == listOf("s2") }
        Assert.assertNull(session.error)
    }

    @Test fun aFailedDeleteKeepsTheEntryAndShowsTheError() {
        loadAll()
        deleteStatus = 500
        dependencies.bookingSettings.deleteCustomService("s1")
        until { session.error != null && !session.busy }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("s1", "s2"), ids())
    }

    @Test fun anAddThatOutlivesTheSessionInsertsNothingButStillCallsBack() {
        loadAll()
        postGate.armed = true
        val added = mutableListOf<CustomService>()
        dependencies.bookingSettings.addCustomService("Nails") { added.add(it) }
        until { postGate.held.count == 0L }
        expireSession()
        postGate.release.countDown()
        until { !session.busy }
        Assert.assertFalse(session.signedIn)
        Assert.assertTrue("The previous account's services must not come back", dependencies.bookingSettings.customServices.isEmpty())
        Assert.assertEquals(listOf(CustomService("created", "Nails")), added)
        Assert.assertFalse(dependencies.bookingSettings.servicesLoaded)
    }

    @Test fun aDeleteThatOutlivesTheSessionChangesNothingAndAddsNoError() {
        loadAll()
        deleteGate.armed = true
        dependencies.bookingSettings.deleteCustomService("s1")
        until { deleteGate.held.count == 0L }
        expireSession()
        deleteGate.release.countDown()
        until { !session.busy }
        Assert.assertTrue(dependencies.bookingSettings.customServices.isEmpty())
        Assert.assertEquals(401, session.error!!.status)
    }

    // Reload after another module's save

    @Test fun aClientSavesReloadReadsThePageAndServicesOnlyOnceTheyWereLoaded() {
        dependencies.clients.setBlocked("c", true) {}
        reloaded()
        Assert.assertFalse(calls.any { it.endsWith("/v1/booking-page") || it.endsWith("/v1/custom-services") })
        loadAll()
        dependencies.clients.setBlocked("c", true) {}
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-page", "GET /v1/custom-services", "GET /v1/booking-requests"), calls.toList())
    }

    // Sign-out

    @Test fun aSuccessfulLogoutClearsTheDataAndTheFlagsAndDropsAnAnswerInFlight() {
        loadAll()
        router.showBookingQr = true
        router.bookingSettingsScreen = true
        readGate.armed = true
        val job = dependencies.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertNull(dependencies.bookingSettings.page)
        Assert.assertTrue(dependencies.bookingSettings.customServices.isEmpty())
        Assert.assertFalse(dependencies.bookingSettings.pageLoaded)
        Assert.assertFalse(dependencies.bookingSettings.servicesLoaded)
        Assert.assertEquals(0, dependencies.bookings.monthDone)
        Assert.assertFalse(router.showBookingQr)
        Assert.assertFalse(router.bookingSettingsScreen)
        readGate.release.countDown()
        until { job.isCompleted }
        Assert.assertNull("The previous account's page must not come back", dependencies.bookingSettings.page)
        Assert.assertFalse(dependencies.bookingSettings.pageLoaded)
    }

    @Test fun anUnauthorizedSignOutClearsTheDataButLeavesTheScreenAndQrFlags() {
        loadAll()
        router.showBookingQr = true
        router.bookingSettingsScreen = true
        expireSession()
        Assert.assertFalse(session.signedIn)
        Assert.assertNull(dependencies.bookingSettings.page)
        Assert.assertTrue(dependencies.bookingSettings.customServices.isEmpty())
        Assert.assertFalse(dependencies.bookingSettings.pageLoaded)
        Assert.assertFalse(dependencies.bookingSettings.servicesLoaded)
        Assert.assertEquals(0, dependencies.bookings.monthDone)
        Assert.assertTrue(router.showBookingQr)
        Assert.assertTrue(router.bookingSettingsScreen)
    }

    @Test fun theLinkFollowsThePageAndIsEmptyWithoutOne() {
        Assert.assertNull(dependencies.bookingSettings.link)
        loadAll()
        Assert.assertEquals(session.api!!.bookingUrl(BookingPage("slug")), dependencies.bookingSettings.link)
        Assert.assertTrue(dependencies.bookingSettings.link!!.endsWith("/book/slug"))
    }

    @Test fun aBookingOriginGivesTheProductDomainLinkAndNoneFollowsTheApiHost() {
        val api = session.api!!
        val page = BookingPage("slug")
        Assert.assertEquals("https://jazu.me/book/slug", ApiBookingSettingsRepository(api, "https://jazu.me/").publicUrl(page))
        Assert.assertEquals(api.bookingUrl(page), ApiBookingSettingsRepository(api, "").publicUrl(page))
    }
}
