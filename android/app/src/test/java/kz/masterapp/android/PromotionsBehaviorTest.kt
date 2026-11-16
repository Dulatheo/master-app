package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kz.masterapp.android.features.promotions.PromotionsViewModel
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
 * Pins what the Promotions module does through the real session coordinator, the real store and
 * repository, and a mock server: request order, the retry when a save overtakes a read, callbacks,
 * banners, the busy lock and sign-out.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PromotionsBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private lateinit var vm: PromotionsViewModel
    private val master = Master("master", "+77000000001", true)
    @Volatile private var promos = listOf<Promotion>()
    @Volatile private var serverToday = today().toString()
    @Volatile private var holdRead = false
    @Volatile private var failHeldRead = false
    @Volatile private var failRead: Int? = null
    @Volatile private var holdSave = false
    @Volatile private var failSave = false
    private val heldRead = CountDownLatch(1)
    private val releaseRead = CountDownLatch(1)
    private val heldSave = CountDownLatch(1)
    private val releaseSave = CountDownLatch(1)
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The last body per "METHOD /path". */
    private val bodies = ConcurrentHashMap<String, String>()

    private fun promo(id: String, from: Long, to: Long, stopped: Boolean = false) =
        Promotion(id, "Promo $id", "percent", 15, today().plusDays(from).toString(), today().plusDays(to).toString(), stopped)
    private fun input(name: String = "New") = PromotionInput(name, "percent", 20, today().toString(), today().plusDays(29).toString())

    @Before fun setup() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val url = request.requestUrl!!
                val key = "${request.method} ${url.encodedPath}"
                calls.add(key)
                bodies[key] = request.body.readUtf8()
                val segments = url.encodedPathSegments
                val id = segments.getOrNull(2)
                val body = when {
                    key == "GET /v1/home" -> wireJson.encodeToString(HomePage(master, day = today().toString()))
                    key == "GET /v1/marked-days" -> "{\"days\":[]}"
                    key == "GET /v1/booking-requests" -> "{\"items\":[]}"
                    key == "PUT /v1/clients/c/block" || key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    key == "GET /v1/promotions" -> {
                        failRead?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        val snapshot = wireJson.encodeToString(PromotionsPage(promos, serverToday))
                        if (holdRead) {
                            holdRead = false
                            heldRead.countDown()
                            check(releaseRead.await(10, TimeUnit.SECONDS))
                            if (failHeldRead) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        }
                        snapshot
                    }
                    segments.getOrNull(1) == "promotions" && request.method != "GET" -> {
                        if (holdSave) {
                            holdSave = false
                            heldSave.countDown()
                            check(releaseSave.await(10, TimeUnit.SECONDS))
                        }
                        if (failSave) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        when {
                            request.method == "DELETE" -> { promos = promos.filterNot { it.id == id }; "{\"ok\":true}" }
                            segments.getOrNull(3) == "stop" -> {
                                promos = promos.map { if (it.id == id) it.copy(stopped = true) else it }
                                wireJson.encodeToString(promos.first { it.id == id })
                            }
                            else -> {
                                val sent = wireJson.decodeFromString<PromotionInput>(bodies[key]!!)
                                val saved = Promotion(id ?: "created", sent.name, sent.kind, sent.value, sent.startsOn, sent.endsOn)
                                promos = promos.filterNot { it.id == saved.id } + saved
                                return MockResponse().setResponseCode(if (id == null) 201 else 200).setBody(wireJson.encodeToString(saved))
                            }
                        }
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
        vm = PromotionsViewModel(dependencies.promotions, session)
        startupLoaded()
        calls.clear()
    }

    @After fun teardown() {
        releaseRead.countDown(); releaseSave.countDown()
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
        val job = vm.load()!!
        until { job.isCompleted }
        calls.clear()
    }

    private fun gets() = calls.count { it == "GET /v1/promotions" }

    @Test fun aLoadSendsOnlyTheGetAndAppliesTheItemsAndTheServersDay() {
        serverToday = today().plusDays(3).toString()
        // Active on the device's day but finished on the server's.
        promos = listOf(promo("p1", -2, 1), promo("p2b", 0, 10), promo("p2a", 0, 10), promo("p3", -1, 10, stopped = true))
        val job = vm.load()!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/promotions"), calls.toList())
        Assert.assertEquals(serverToday, vm.today)
        Assert.assertEquals(4, dependencies.promotions.items.size)
        Assert.assertEquals(2, dependencies.promotions.activeCount)
        Assert.assertEquals(listOf("p2a", "p2b"), vm.items("active").map { it.id }.sorted())
        Assert.assertEquals(listOf("p1", "p2a", "p2b"), dependencies.promotions.on(today().toString()).map { it.id })
        Assert.assertEquals(listOf("p1", "p3"), vm.items("finished").map { it.id })
    }

    @Test fun aSaveThatOvertakesARunningLoadMakesItSendAgainAndTheSecondAnswerWins() {
        promos = listOf(promo("old", -1, 10))
        serverToday = today().toString()
        holdRead = true
        val job = vm.load()!!
        until { heldRead.count == 0L }
        serverToday = today().plusDays(1).toString()
        var saved = false
        vm.save(null, input()) { saved = true }
        until { saved && !session.busy }
        releaseRead.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/promotions", "POST /v1/promotions", "GET /v1/promotions"), calls.toList())
        Assert.assertEquals(listOf("old", "created"), dependencies.promotions.items.map { it.id })
        Assert.assertEquals(serverToday, vm.today)
        Assert.assertNull(session.error)
    }

    @Test fun anErrorFromAnOvertakenLoadIsRetriedInsteadOfReported() {
        promos = listOf(promo("old", -1, 10))
        holdRead = true
        failHeldRead = true
        val job = vm.load()!!
        until { heldRead.count == 0L }
        var saved = false
        vm.save(null, input()) { saved = true }
        until { saved && !session.busy }
        releaseRead.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/promotions", "POST /v1/promotions", "GET /v1/promotions"), calls.toList())
        Assert.assertEquals(listOf("old", "created"), dependencies.promotions.items.map { it.id })
        Assert.assertNull(session.error)
    }

    @Test fun aLoadStartedDuringASaveIsSentOnlyAfterTheSaveCompletes() {
        holdSave = true
        var saved = false
        vm.save(null, input()) { saved = true }
        until { heldSave.count == 0L }
        val job = vm.load()!!
        settle()
        Assert.assertEquals(listOf("POST /v1/promotions"), calls.toList())
        releaseSave.countDown()
        until { job.isCompleted }
        Assert.assertTrue(saved)
        Assert.assertEquals(listOf("POST /v1/promotions", "GET /v1/promotions"), calls.toList())
    }

    @Test fun aNewerLoadDropsTheOlderAnswerWithoutARetry() {
        promos = listOf(promo("old", -1, 10))
        holdRead = true
        val first = vm.load()!!
        until { heldRead.count == 0L }
        promos = listOf(promo("new", -1, 10))
        val second = vm.load()!!
        until { second.isCompleted }
        releaseRead.countDown()
        until { first.isCompleted }
        Assert.assertEquals(2, gets())
        Assert.assertEquals(listOf("new"), dependencies.promotions.items.map { it.id })
        Assert.assertNull(session.error)
    }

    @Test fun savingANewPromotionSendsAPostAndAppendsTheAnswerThenCallbackThenBanner() {
        promos = listOf(promo("p1", -1, 10))
        loadAll()
        var bannerInCallback: String? = "unset"
        var busyInCallback = false
        var saved = false
        vm.save(null, input("  Fresh ")) { saved = true; bannerInCallback = session.banner?.key; busyInCallback = session.busy }
        // A second save while the first runs sends nothing.
        vm.save(null, input("Ignored")) { Assert.fail("Ignored while busy") }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("POST /v1/promotions"), calls.toList())
        val sent = wireJson.parseToJsonElement(bodies["POST /v1/promotions"]!!).jsonObject
        Assert.assertEquals(setOf("name", "kind", "value", "startsOn", "endsOn"), sent.keys)
        Assert.assertEquals("percent", sent["kind"]!!.jsonPrimitive.content)
        Assert.assertEquals("20", sent["value"]!!.jsonPrimitive.content)
        Assert.assertEquals(listOf("p1", "created"), dependencies.promotions.items.map { it.id })
        Assert.assertNull("The callback runs before the banner", bannerInCallback)
        Assert.assertTrue("The callback runs while busy", busyInCallback)
        Assert.assertEquals("banner.promotionSaved", session.banner?.key)
    }

    @Test fun savingAnEditedPromotionSendsAPutAndMovesItToTheEnd() {
        promos = listOf(promo("p1", -1, 10), promo("p2", -1, 10))
        loadAll()
        var saved = false
        vm.save("p1", input("Renamed")) { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/promotions/p1"), calls.toList())
        Assert.assertEquals(listOf("p2", "p1"), dependencies.promotions.items.map { it.id })
        Assert.assertEquals("Renamed", dependencies.promotions.items.last().name)
    }

    @Test fun stopReplacesThePromotionInPlaceAndDeleteRemovesIt() {
        promos = listOf(promo("p1", -1, 10), promo("p2", -1, 10))
        loadAll()
        var done = false
        vm.stop("p1") { done = true }
        until { done && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/promotions/p1/stop"), calls.toList())
        Assert.assertEquals("{}", bodies["PUT /v1/promotions/p1/stop"])
        Assert.assertEquals(listOf("p1", "p2"), dependencies.promotions.items.map { it.id })
        Assert.assertTrue(dependencies.promotions.items.first().stopped)
        Assert.assertEquals("banner.promotionStopped", session.banner?.key)
        calls.clear()
        session.banner = null
        done = false
        vm.delete("p2") { done = true }
        until { done && !session.busy }
        Assert.assertEquals(listOf("DELETE /v1/promotions/p2"), calls.toList())
        Assert.assertEquals(listOf("p1"), dependencies.promotions.items.map { it.id })
        Assert.assertEquals("banner.promotionDeleted", session.banner?.key)
    }

    @Test fun aFailedSaveShowsTheErrorAndChangesNothing() {
        promos = listOf(promo("p1", -1, 10))
        loadAll()
        failSave = true
        vm.save(null, input()) { Assert.fail("No callback after a failure") }
        until { session.error != null && !session.busy }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("p1"), dependencies.promotions.items.map { it.id })
        Assert.assertNull(session.banner)
        Assert.assertEquals(listOf("POST /v1/promotions"), calls.toList())
    }

    @Test fun aSaveStartedWhileAnotherRunsIsIgnored() {
        holdSave = true
        var saved = false
        vm.save(null, input()) { saved = true }
        until { heldSave.count == 0L }
        Assert.assertTrue(vm.busy)
        vm.stop("p1") { Assert.fail("Ignored while busy") }
        releaseSave.countDown()
        until { saved && !session.busy }
        Assert.assertEquals(listOf("POST /v1/promotions"), calls.toList())
    }

    @Test fun aFailedLoadGoesToTheSharedErrorAndKeepsTheList() {
        promos = listOf(promo("p1", -1, 10))
        loadAll()
        failRead = 500
        val job = vm.load()!!
        until { job.isCompleted }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("p1"), dependencies.promotions.items.map { it.id })
    }

    @Test fun anUnauthorizedLoadSignsOut() {
        failRead = 401
        val job = vm.load()!!
        until { job.isCompleted && !session.signedIn }
        Assert.assertTrue(dependencies.promotions.items.isEmpty())
    }

    @Test fun signOutEmptiesTheListKeepsTheDayAndDropsAnAnswerInFlight() {
        serverToday = today().plusDays(3).toString()
        promos = listOf(promo("p1", -1, 10))
        router.promotionsScreen = true
        loadAll()
        Assert.assertEquals(serverToday, vm.today)
        holdRead = true
        val job = vm.load()!!
        until { heldRead.count == 0L }
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertTrue(vm.isEmpty)
        Assert.assertEquals(serverToday, vm.today)
        Assert.assertFalse(router.promotionsScreen)
        releaseRead.countDown()
        until { job.isCompleted }
        Assert.assertTrue("The previous account's list must not come back", vm.isEmpty)
        Assert.assertEquals(1, gets())
    }

    @Test fun aClientSavesReloadDoesNotReadPromotions() {
        var saved = false
        dependencies.clients.setBlocked("c", true) { saved = true }
        until { saved && !session.busy && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(0, gets())
    }
}
