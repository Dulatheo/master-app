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
 * Pins what the Booking settings module does through the real `AppState` coordinator, the real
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
    private lateinit var state: AppState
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
        val session = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        state = AppState(ApplicationProvider.getApplicationContext<Application>(), session, endpoint)
        store.put("state", state)
        until { state.workspace != null && !state.refreshing && calls.contains("GET /v1/booking-requests") }
        calls.clear()
    }

    @After fun teardown() {
        listOf(readGate, putGate, postGate, deleteGate).forEach { it.release.countDown() }
        store.clear(); server.shutdown()
    }

    private fun until(check: () -> Boolean) {
        val deadline = System.nanoTime() + TimeUnit.SECONDS.toNanos(10)
        while (System.nanoTime() < deadline) {
            // Moves the paused clock too, so a delay() in a waiting read (readCurrent polls every 25 ms) can fire.
            shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30))
            if (check()) return
            Thread.sleep(10)
        }
        Assert.fail("Timed out; error=${state.error?.message}")
    }

    /** Lets waiting reads poll a few times, to show that nothing is sent. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private fun loadAll() {
        val pageJob = state.bookingSettings.loadPage()!!
        val servicesJob = state.bookingSettings.loadCustomServices()!!
        until { pageJob.isCompleted && servicesJob.isCompleted }
        calls.clear()
    }

    private fun pageCalls() = calls.filter { it.endsWith("/v1/booking-page") }
    private fun reloaded() = until { !state.busy && calls.contains("GET /v1/booking-requests") }
    private fun sentBody(key: String) = wireJson.parseToJsonElement(bodies[key]!!).jsonObject
    private fun ids() = state.bookingSettings.customServices.map { it.id }

    /** What any request answered with 401 does: the session is gone and the master is signed out. */
    private fun expireSession() {
        state.api!!.clearSession()
        state.fail(ApiFailure(401, "backend.sessionExpired"))
    }

    // Reads

    @Test fun aLoadSendsOnlyTheGetAndAppliesThePageAndMonthDone() {
        page = BookingPage("slug", enabled = true, autoConfirm = true)
        val job = state.bookingSettings.loadPage()!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/booking-page"), calls.toList())
        Assert.assertEquals(BookingPage("slug", enabled = true, autoConfirm = true), state.bookingSettings.page)
        Assert.assertEquals(7, state.bookings.monthDone)
        Assert.assertTrue(state.bookingSettings.pageLoaded)
        Assert.assertFalse(state.bookingSettings.servicesLoaded)
    }

    @Test fun aServicesLoadSendsOnlyTheGetAndMarksThemLoaded() {
        val job = state.bookingSettings.loadCustomServices()!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/custom-services"), calls.toList())
        Assert.assertEquals(listOf("s1", "s2"), ids())
        Assert.assertTrue(state.bookingSettings.servicesLoaded)
    }

    @Test fun aSaveThatOvertakesARunningLoadMakesItSendAgainAndTheSecondAnswerWins() {
        readGate.armed = true
        val job = state.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        state.bookingSettings.setAutoConfirm(true)
        until { !state.busy && calls.contains("PUT /v1/booking-page") }
        readGate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/booking-page", "PUT /v1/booking-page", "GET /v1/booking-page"), pageCalls())
        Assert.assertEquals(true, state.bookingSettings.page?.autoConfirm)
        Assert.assertNull(state.error)
    }

    @Test fun aLoadStartedDuringASaveIsSentOnlyAfterTheSaveCompletes() {
        putGate.armed = true
        state.bookingSettings.setClientsOnly(true)
        until { putGate.held.count == 0L }
        val job = state.bookingSettings.loadPage()!!
        settle()
        Assert.assertEquals(listOf("PUT /v1/booking-page"), pageCalls())
        putGate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/booking-page"), pageCalls())
        Assert.assertEquals(true, state.bookingSettings.page?.clientsOnly)
    }

    @Test fun aNewerLoadDropsTheOlderAnswerWithoutARetry() {
        page = BookingPage("old")
        readGate.armed = true
        val first = state.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        page = BookingPage("new")
        val second = state.bookingSettings.loadPage()!!
        until { second.isCompleted }
        readGate.release.countDown()
        until { first.isCompleted }
        Assert.assertEquals(2, pageCalls().size)
        Assert.assertEquals("new", state.bookingSettings.page?.slug)
        Assert.assertNull(state.error)
    }

    @Test fun aFailedLoadKeepsTheDataAndShowsTheError() {
        loadAll()
        readStatus = 500
        val job = state.bookingSettings.loadPage()!!
        until { job.isCompleted }
        Assert.assertEquals(500, state.error!!.status)
        Assert.assertEquals("slug", state.bookingSettings.page?.slug)
        Assert.assertEquals(7, state.bookings.monthDone)
    }

    // Switches

    @Test fun eachSwitchSendsItsOneFieldThenReloadsInOrder() {
        loadAll()
        val switches = listOf<Pair<(Boolean) -> Unit, String>>(
            state.bookingSettings::setEnabled to "enabled", state.bookingSettings::setAutoConfirm to "autoConfirm", state.bookingSettings::setClientsOnly to "clientsOnly")
        for ((setter, field) in switches) {
            calls.clear()
            setter(true)
            reloaded()
            Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-page", "GET /v1/custom-services", "GET /v1/booking-requests"), calls.toList())
            Assert.assertEquals(buildJsonObject { put(field, true) }, sentBody("PUT /v1/booking-page"))
            Assert.assertNull(state.banner)
        }
        Assert.assertEquals(BookingPage("slug", enabled = true, autoConfirm = true, clientsOnly = true), state.bookingSettings.page)
    }

    @Test fun theAnswerOfTheSaveIsIgnoredAndTheReloadDecides() {
        loadAll()
        state.bookingSettings.setAutoConfirm(true)
        reloaded()
        Assert.assertEquals(BookingPage("slug", autoConfirm = true), state.bookingSettings.page)
        Assert.assertNotEquals("decoy", state.bookingSettings.page?.slug)
    }

    @Test fun aSaveBeforeThePageWasLoadedLeavesItEmptyAndDoesNotReadIt() {
        state.bookingSettings.setEnabled(true)
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/booking-page", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertNull(state.bookingSettings.page)
        Assert.assertFalse(state.bookingSettings.pageLoaded)
    }

    @Test fun aFailedSaveShowsTheErrorWithoutReloadAndChangesNothing() {
        loadAll()
        putStatus = 500
        state.bookingSettings.setAutoConfirm(true)
        until { state.error != null && !state.busy }
        Assert.assertEquals(500, state.error!!.status)
        Assert.assertEquals(listOf("PUT /v1/booking-page"), calls.toList())
        Assert.assertEquals(false, state.bookingSettings.page?.autoConfirm)
        Assert.assertNull(state.banner)
    }

    @Test fun aSaveStartedWhileAnotherRunsIsIgnored() {
        putGate.armed = true
        state.bookingSettings.setEnabled(true)
        until { putGate.held.count == 0L }
        Assert.assertTrue(state.busy)
        state.bookingSettings.setClientsOnly(true)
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
        state.bookingSettings.addCustomService("  Nails  ") { added = it }
        until { added != null && !state.busy }
        Assert.assertEquals(listOf("POST /v1/custom-services"), calls.toList())
        // `Api.create` adds a `requestId` to every POST; only the name is the caller's.
        Assert.assertEquals(setOf("name", "requestId"), sentBody("POST /v1/custom-services").keys)
        Assert.assertEquals("Nails", sentBody("POST /v1/custom-services")["name"]!!.jsonPrimitive.content)
        Assert.assertEquals(CustomService("s1", "Nails"), added)
        Assert.assertEquals(listOf("s2", "s1"), ids())
        Assert.assertEquals("Nails", state.bookingSettings.customServices.last().name)
        Assert.assertNull(state.banner)
    }

    @Test fun deletingRemovesTheEntryAndSendsNoReload() {
        loadAll()
        state.bookingSettings.deleteCustomService("s1")
        until { !state.busy && ids() == listOf("s2") }
        Assert.assertEquals(listOf("DELETE /v1/custom-services/s1"), calls.toList())
        Assert.assertNull(state.error)
    }

    @Test fun deletingWithANotFoundAnswerStillRemovesTheEntry() {
        loadAll()
        deleteStatus = 404
        state.bookingSettings.deleteCustomService("s1")
        until { !state.busy && ids() == listOf("s2") }
        Assert.assertNull(state.error)
    }

    @Test fun aFailedDeleteKeepsTheEntryAndShowsTheError() {
        loadAll()
        deleteStatus = 500
        state.bookingSettings.deleteCustomService("s1")
        until { state.error != null && !state.busy }
        Assert.assertEquals(500, state.error!!.status)
        Assert.assertEquals(listOf("s1", "s2"), ids())
    }

    @Test fun anAddThatOutlivesTheSessionInsertsNothingButStillCallsBack() {
        loadAll()
        postGate.armed = true
        val added = mutableListOf<CustomService>()
        state.bookingSettings.addCustomService("Nails") { added.add(it) }
        until { postGate.held.count == 0L }
        expireSession()
        postGate.release.countDown()
        until { !state.busy }
        Assert.assertFalse(state.signedIn)
        Assert.assertTrue("The previous account's services must not come back", state.bookingSettings.customServices.isEmpty())
        Assert.assertEquals(listOf(CustomService("created", "Nails")), added)
        Assert.assertFalse(state.bookingSettings.servicesLoaded)
    }

    @Test fun aDeleteThatOutlivesTheSessionChangesNothingAndAddsNoError() {
        loadAll()
        deleteGate.armed = true
        state.bookingSettings.deleteCustomService("s1")
        until { deleteGate.held.count == 0L }
        expireSession()
        deleteGate.release.countDown()
        until { !state.busy }
        Assert.assertTrue(state.bookingSettings.customServices.isEmpty())
        Assert.assertEquals(401, state.error!!.status)
    }

    // Reload after another module's save

    @Test fun aClientSavesReloadReadsThePageAndServicesOnlyOnceTheyWereLoaded() {
        state.clients.setBlocked("c", true) {}
        reloaded()
        Assert.assertFalse(calls.any { it.endsWith("/v1/booking-page") || it.endsWith("/v1/custom-services") })
        loadAll()
        state.clients.setBlocked("c", true) {}
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-page", "GET /v1/custom-services", "GET /v1/booking-requests"), calls.toList())
    }

    // Sign-out

    @Test fun aSuccessfulLogoutClearsTheDataAndTheFlagsAndDropsAnAnswerInFlight() {
        loadAll()
        state.showBookingQr = true
        state.bookingSettingsScreen = true
        readGate.armed = true
        val job = state.bookingSettings.loadPage()!!
        until { readGate.held.count == 0L }
        state.logout()
        until { !state.busy && !state.signedIn }
        Assert.assertNull(state.bookingSettings.page)
        Assert.assertTrue(state.bookingSettings.customServices.isEmpty())
        Assert.assertFalse(state.bookingSettings.pageLoaded)
        Assert.assertFalse(state.bookingSettings.servicesLoaded)
        Assert.assertEquals(0, state.bookings.monthDone)
        Assert.assertFalse(state.showBookingQr)
        Assert.assertFalse(state.bookingSettingsScreen)
        readGate.release.countDown()
        until { job.isCompleted }
        Assert.assertNull("The previous account's page must not come back", state.bookingSettings.page)
        Assert.assertFalse(state.bookingSettings.pageLoaded)
    }

    @Test fun anUnauthorizedSignOutClearsTheDataButLeavesTheScreenAndQrFlags() {
        loadAll()
        state.showBookingQr = true
        state.bookingSettingsScreen = true
        expireSession()
        Assert.assertFalse(state.signedIn)
        Assert.assertNull(state.bookingSettings.page)
        Assert.assertTrue(state.bookingSettings.customServices.isEmpty())
        Assert.assertFalse(state.bookingSettings.pageLoaded)
        Assert.assertFalse(state.bookingSettings.servicesLoaded)
        Assert.assertEquals(0, state.bookings.monthDone)
        Assert.assertTrue(state.showBookingQr)
        Assert.assertTrue(state.bookingSettingsScreen)
    }

    @Test fun theLinkFollowsThePageAndIsEmptyWithoutOne() {
        Assert.assertNull(state.bookingSettings.link)
        loadAll()
        Assert.assertEquals(state.api!!.bookingUrl(BookingPage("slug")), state.bookingSettings.link)
        Assert.assertTrue(state.bookingSettings.link!!.endsWith("/book/slug"))
    }
}
