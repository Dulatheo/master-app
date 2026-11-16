package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kz.masterapp.android.features.history.HistoryViewModel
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
 * Pins what the History module does through the real session coordinator, the real store and
 * repository, and a mock server: the query sent, stale answers and errors, the workspace merge,
 * the re-read after a save, the note save and sign-out.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HistoryBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private val router get() = dependencies.router
    private lateinit var vm: HistoryViewModel
    private val master = Master("master", "+77000000001", true)
    @Volatile private var holdHome = false
    /** The period whose next history request waits for [releaseHistory]. */
    @Volatile private var holdPeriod: String? = null
    @Volatile private var failHeld = false
    @Volatile private var historyStatus: Int? = null
    @Volatile private var failNote = false
    @Volatile private var firstPageMonthDone = 5
    private val heldHome = CountDownLatch(1)
    private val releaseHome = CountDownLatch(1)
    private val heldHistory = CountDownLatch(1)
    private val releaseHistory = CountDownLatch(1)
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The query string of every history request. */
    private val queries = CopyOnWriteArrayList<String>()
    /** The last body per "METHOD /path". */
    private val bodies = ConcurrentHashMap<String, String>()

    private fun visit(id: String, daysAgo: Long = 2) = Event(id, "booking",
        start = "${today().minusDays(daysAgo)}T10:00:00Z", end = "${today().minusDays(daysAgo)}T10:30:00Z", status = "scheduled")

    private fun historyFor(period: String, cursor: String?): HistoryPage = when {
        cursor != null -> HistoryPage(listOf(visit("m2"), visit("m3")), monthDone = firstPageMonthDone, stats = HistoryStats(3, 0, 1500))
        period == "week" -> HistoryPage(listOf(visit("w1")), monthDone = 6, stats = HistoryStats(1, 0, 500))
        else -> HistoryPage(listOf(visit("m1"), visit("m2")), monthDone = firstPageMonthDone, nextCursor = "a+b==", stats = HistoryStats(2, 0, 1000))
    }

    private fun start(holdHome: Boolean = false) {
        this.holdHome = holdHome
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val url = request.requestUrl!!
                val key = "${request.method} ${url.encodedPath}"
                calls.add(key)
                bodies[key] = request.body.readUtf8()
                val body = when {
                    key == "GET /v1/home" -> {
                        val snapshot = wireJson.encodeToString(HomePage(master, listOf(visit("base", 0)), day = today().toString()))
                        if (this@HistoryBehaviorTest.holdHome) {
                            this@HistoryBehaviorTest.holdHome = false
                            heldHome.countDown()
                            check(releaseHome.await(10, TimeUnit.SECONDS))
                        }
                        snapshot
                    }
                    key == "GET /v1/marked-days" -> "{\"days\":[]}"
                    key == "GET /v1/booking-requests" -> "{\"items\":[]}"
                    key == "PUT /v1/clients/c/block" || key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    key == "GET /v1/history" -> {
                        queries.add(url.encodedQuery!!)
                        historyStatus?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        val period = url.queryParameter("period")!!
                        val snapshot = wireJson.encodeToString(historyFor(period, url.queryParameter("cursor")))
                        if (holdPeriod == period) {
                            holdPeriod = null
                            heldHistory.countDown()
                            check(releaseHistory.await(10, TimeUnit.SECONDS))
                            if (failHeld) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        }
                        snapshot
                    }
                    request.method == "PUT" && url.encodedPath.endsWith("/note") -> {
                        if (failNote) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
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
        vm = HistoryViewModel(dependencies.history, session)
        if (holdHome) until { heldHome.count == 0L }
        else {
            startupLoaded()
            calls.clear()
        }
    }

    @After fun teardown() {
        releaseHistory.countDown(); releaseHome.countDown()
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

    private fun load(period: HistoryPeriod = HistoryPeriod.MONTH, filter: HistoryFilter = HistoryFilter.ALL) {
        val job = vm.load(period, filter)!!
        until { job.isCompleted }
    }

    private fun historyGets() = calls.count { it == "GET /v1/history" }

    private fun saveAndWait() {
        session.mutate({ it.blockClient("c", true) })
        until { !session.busy }
    }

    @Test fun theFirstLoadSendsTheQueryAndAppliesThePageToTheStoreAndTheWorkspace() {
        start()
        load()
        Assert.assertEquals(listOf("GET /v1/history"), calls.toList())
        Assert.assertEquals(listOf("period=month&filter=all&limit=20"), queries.toList())
        Assert.assertEquals(listOf("m1", "m2"), dependencies.history.items.map { it.id })
        Assert.assertEquals("a+b==", dependencies.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), dependencies.history.stats)
        Assert.assertFalse(dependencies.history.loading)
        Assert.assertTrue(dependencies.history.loaded)
        Assert.assertEquals(5, dependencies.bookings.monthDone)
        Assert.assertEquals(setOf("base", "m1", "m2"), dependencies.bookings.events.map { it.id }.toSet())
        Assert.assertNull(session.error)
    }

    @Test fun changingThePeriodEmptiesTheListAndCursorAtOnceKeepsTheStatsAndSendsTheNewQuery() {
        start()
        load()
        holdPeriod = "week"
        val job = vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)!!
        Assert.assertTrue(dependencies.history.items.isEmpty())
        Assert.assertNull(dependencies.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), dependencies.history.stats)
        Assert.assertTrue(dependencies.history.loading)
        until { heldHistory.count == 0L }
        Assert.assertEquals("period=week&filter=all&limit=20", queries.last())
        releaseHistory.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("w1"), dependencies.history.items.map { it.id })
        Assert.assertEquals(HistoryStats(1, 0, 500), dependencies.history.stats)
        Assert.assertEquals(6, dependencies.bookings.monthDone)
    }

    @Test fun changingTheFilterSendsItAndRefreshKeepsThePeriodAndFilter() {
        start()
        load()
        load(HistoryPeriod.WEEK, HistoryFilter.NO_SHOW)
        Assert.assertEquals("period=week&filter=no_show&limit=20", queries.last())
        val job = vm.refresh()!!
        until { job.isCompleted }
        Assert.assertEquals("period=week&filter=no_show&limit=20", queries.last())
        Assert.assertEquals(3, queries.size)
    }

    @Test fun loadingMoreSendsTheUrlEncodedCursorAndAppendsWithoutDuplicates() {
        start()
        load()
        vm.loadMoreIfNeeded("m2")
        until { dependencies.history.items.size == 3 && !dependencies.history.loading }
        Assert.assertEquals("period=month&filter=all&limit=20&cursor=a%2Bb%3D%3D", queries.last())
        Assert.assertEquals(listOf("m1", "m2", "m3"), dependencies.history.items.map { it.id })
        Assert.assertNull(dependencies.history.cursor)
        Assert.assertEquals(HistoryStats(3, 0, 1500), dependencies.history.stats)
        // The last page has no cursor: nothing more is sent.
        vm.loadMoreIfNeeded("m3")
        settle()
        Assert.assertEquals(2, historyGets())
    }

    @Test fun loadingMoreSendsNothingWhileALoadRuns() {
        start()
        load()
        holdPeriod = "month"
        val job = vm.refresh()!!
        until { heldHistory.count == 0L }
        Assert.assertEquals("a+b==", dependencies.history.cursor)
        vm.loadMoreIfNeeded("m2")
        settle()
        Assert.assertEquals(2, historyGets())
        releaseHistory.countDown()
        until { job.isCompleted }
        Assert.assertEquals(2, historyGets())
    }

    @Test fun aStaleSuccessIsNotAppliedAndTheSpinnerFollowsTheLatestLoad() {
        start()
        holdPeriod = "month"
        val first = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { heldHistory.count == 0L }
        val second = vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)!!
        until { second.isCompleted }
        Assert.assertEquals(listOf("w1"), dependencies.history.items.map { it.id })
        Assert.assertFalse(dependencies.history.loading)
        releaseHistory.countDown()
        until { first.isCompleted }
        Assert.assertEquals(listOf("w1"), dependencies.history.items.map { it.id })
        Assert.assertFalse(dependencies.history.loading)
        Assert.assertEquals(6, dependencies.bookings.monthDone)
        Assert.assertNull(session.error)
    }

    @Test fun aStaleFailureIsDroppedSilently() {
        start()
        holdPeriod = "month"
        failHeld = true
        val first = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { heldHistory.count == 0L }
        val second = vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)!!
        until { second.isCompleted }
        releaseHistory.countDown()
        until { first.isCompleted }
        Assert.assertNull(session.error)
        Assert.assertEquals(listOf("w1"), dependencies.history.items.map { it.id })
        Assert.assertFalse(dependencies.history.loading)
    }

    @Test fun aFailureOfTheLatestLoadIsShownAndKeepsTheList() {
        start()
        load()
        historyStatus = 500
        val job = vm.refresh()!!
        until { job.isCompleted }
        Assert.assertNotNull(session.error)
        Assert.assertEquals(listOf("m1", "m2"), dependencies.history.items.map { it.id })
        Assert.assertFalse(dependencies.history.loading)
        Assert.assertTrue(session.signedIn)
    }

    @Test fun anUnauthorizedLoadSignsOut() {
        start()
        historyStatus = 401
        val job = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { job.isCompleted && !session.signedIn }
        Assert.assertNull(session.workspace)
    }

    @Test fun aSaveAfterALoadReadsPageOneAgainForTheCurrentPeriodAndFilterInTheReloadOrder() {
        start()
        load(HistoryPeriod.MONTH, HistoryFilter.DONE)
        vm.loadMoreIfNeeded("m2")
        until { dependencies.history.items.size == 3 && !dependencies.history.loading }
        calls.clear(); queries.clear()
        saveAndWait()
        Assert.assertEquals(listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/history", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals(listOf("period=month&filter=done&limit=20"), queries.toList())
        Assert.assertEquals(listOf("m1", "m2"), dependencies.history.items.map { it.id })
        Assert.assertEquals("a+b==", dependencies.history.cursor)
        Assert.assertNull(session.error)
        Assert.assertNull(session.notice)
    }

    @Test fun aSaveWithoutAPriorLoadSendsNoHistoryRequest() {
        start()
        saveAndWait()
        Assert.assertEquals(0, historyGets())
        Assert.assertEquals(listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
    }

    @Test fun aPageThatArrivesBeforeTheFirstHomeIsKeptButNeverMarksHistoryLoadedOrTouchesMonthDone() {
        firstPageMonthDone = 7
        start(holdHome = true)
        Assert.assertNull(session.workspace)
        val job = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("m1", "m2"), dependencies.history.items.map { it.id })
        Assert.assertEquals("a+b==", dependencies.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), dependencies.history.stats)
        Assert.assertEquals(0, dependencies.bookings.monthDone)
        Assert.assertNull(session.workspace)
        Assert.assertFalse(dependencies.history.loaded)
        releaseHome.countDown()
        startupLoaded()
        Assert.assertTrue(dependencies.bookings.events.none { it.id.startsWith("m") })
        calls.clear()
        saveAndWait()
        Assert.assertEquals(0, historyGets())
        Assert.assertEquals(0, dependencies.bookings.monthDone)
    }

    @Test fun savingANoteSendsOnePutUpdatesBothListsAndReloadsNothing() {
        start()
        load()
        calls.clear()
        var saved = false
        dependencies.bookings.saveNote("m1", "  New note  ") { saved = true }
        until { saved && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/bookings/m1/note"), calls.toList())
        Assert.assertEquals("{\"note\":\"New note\"}", bodies["PUT /v1/bookings/m1/note"])
        Assert.assertEquals("New note", dependencies.history.items.first { it.id == "m1" }.note)
        Assert.assertEquals("", dependencies.history.items.first { it.id == "m2" }.note)
        Assert.assertEquals("New note", dependencies.bookings.events.first { it.id == "m1" }.note)
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/m1/note"), calls.toList())
        Assert.assertNull(session.error)
    }

    @Test fun aFailedNoteSaveChangesNothingAndShowsTheError() {
        start()
        load()
        failNote = true
        dependencies.bookings.saveNote("m1", "New note") { Assert.fail("Not saved") }
        until { !session.busy && session.error != null }
        Assert.assertEquals("", dependencies.history.items.first { it.id == "m1" }.note)
        Assert.assertEquals("", dependencies.bookings.events.first { it.id == "m1" }.note)
    }

    @Test fun signOutEmptiesEverythingZeroesTheStatsAndDropsAnAnswerInFlight() {
        start()
        router.historyScreen = true
        load(HistoryPeriod.WEEK, HistoryFilter.DONE)
        Assert.assertTrue(dependencies.history.loaded)
        holdPeriod = "week"
        val inFlight = vm.refresh()!!
        until { heldHistory.count == 0L }
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertTrue(dependencies.history.items.isEmpty())
        Assert.assertNull(dependencies.history.cursor)
        Assert.assertEquals(HistoryStats(), dependencies.history.stats)
        Assert.assertFalse(dependencies.history.loading)
        Assert.assertFalse(dependencies.history.loaded)
        Assert.assertFalse(router.historyScreen)
        releaseHistory.countDown()
        until { inFlight.isCompleted }
        Assert.assertTrue("The previous account's history must not come back", dependencies.history.items.isEmpty())
        Assert.assertEquals(HistoryStats(), dependencies.history.stats)
        Assert.assertEquals(2, historyGets())
    }
}
