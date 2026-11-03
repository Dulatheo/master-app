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
 * Pins what the History module does through the real `AppState` coordinator, the real store and
 * repository, and a mock server: the query sent, stale answers and errors, the workspace merge,
 * the re-read after a save, the note save and sign-out.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HistoryBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var state: AppState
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
        val session = MemorySessionStore().apply { write(endpoint, Session("token", "2099-01-01T00:00:00Z", master.id)) }
        state = AppState(ApplicationProvider.getApplicationContext<Application>(), session, endpoint)
        store.put("state", state)
        vm = HistoryViewModel(state.history, state.session)
        if (holdHome) until { heldHome.count == 0L }
        else {
            until { state.workspace != null && !state.refreshing && calls.contains("GET /v1/booking-requests") }
            calls.clear()
        }
    }

    @After fun teardown() {
        releaseHistory.countDown(); releaseHome.countDown()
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

    private fun load(period: HistoryPeriod = HistoryPeriod.MONTH, filter: HistoryFilter = HistoryFilter.ALL) {
        val job = vm.load(period, filter)!!
        until { job.isCompleted }
    }

    private fun historyGets() = calls.count { it == "GET /v1/history" }

    private fun saveAndWait() {
        state.mutate({ it.blockClient("c", true) })
        until { !state.busy }
    }

    @Test fun theFirstLoadSendsTheQueryAndAppliesThePageToTheStoreAndTheWorkspace() {
        start()
        load()
        Assert.assertEquals(listOf("GET /v1/history"), calls.toList())
        Assert.assertEquals(listOf("period=month&filter=all&limit=20"), queries.toList())
        Assert.assertEquals(listOf("m1", "m2"), state.history.items.map { it.id })
        Assert.assertEquals("a+b==", state.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), state.history.stats)
        Assert.assertFalse(state.history.loading)
        Assert.assertTrue(state.history.loaded)
        Assert.assertEquals(5, state.bookings.monthDone)
        Assert.assertEquals(setOf("base", "m1", "m2"), state.bookings.events.map { it.id }.toSet())
        Assert.assertNull(state.error)
    }

    @Test fun changingThePeriodEmptiesTheListAndCursorAtOnceKeepsTheStatsAndSendsTheNewQuery() {
        start()
        load()
        holdPeriod = "week"
        val job = vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)!!
        Assert.assertTrue(state.history.items.isEmpty())
        Assert.assertNull(state.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), state.history.stats)
        Assert.assertTrue(state.history.loading)
        until { heldHistory.count == 0L }
        Assert.assertEquals("period=week&filter=all&limit=20", queries.last())
        releaseHistory.countDown()
        until { job.isCompleted }
        Assert.assertEquals(listOf("w1"), state.history.items.map { it.id })
        Assert.assertEquals(HistoryStats(1, 0, 500), state.history.stats)
        Assert.assertEquals(6, state.bookings.monthDone)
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
        until { state.history.items.size == 3 && !state.history.loading }
        Assert.assertEquals("period=month&filter=all&limit=20&cursor=a%2Bb%3D%3D", queries.last())
        Assert.assertEquals(listOf("m1", "m2", "m3"), state.history.items.map { it.id })
        Assert.assertNull(state.history.cursor)
        Assert.assertEquals(HistoryStats(3, 0, 1500), state.history.stats)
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
        Assert.assertEquals("a+b==", state.history.cursor)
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
        Assert.assertEquals(listOf("w1"), state.history.items.map { it.id })
        Assert.assertFalse(state.history.loading)
        releaseHistory.countDown()
        until { first.isCompleted }
        Assert.assertEquals(listOf("w1"), state.history.items.map { it.id })
        Assert.assertFalse(state.history.loading)
        Assert.assertEquals(6, state.bookings.monthDone)
        Assert.assertNull(state.error)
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
        Assert.assertNull(state.error)
        Assert.assertEquals(listOf("w1"), state.history.items.map { it.id })
        Assert.assertFalse(state.history.loading)
    }

    @Test fun aFailureOfTheLatestLoadIsShownAndKeepsTheList() {
        start()
        load()
        historyStatus = 500
        val job = vm.refresh()!!
        until { job.isCompleted }
        Assert.assertNotNull(state.error)
        Assert.assertEquals(listOf("m1", "m2"), state.history.items.map { it.id })
        Assert.assertFalse(state.history.loading)
        Assert.assertTrue(state.signedIn)
    }

    @Test fun anUnauthorizedLoadSignsOut() {
        start()
        historyStatus = 401
        val job = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { job.isCompleted && !state.signedIn }
        Assert.assertNull(state.workspace)
    }

    @Test fun aSaveAfterALoadReadsPageOneAgainForTheCurrentPeriodAndFilterInTheReloadOrder() {
        start()
        load(HistoryPeriod.MONTH, HistoryFilter.DONE)
        vm.loadMoreIfNeeded("m2")
        until { state.history.items.size == 3 && !state.history.loading }
        calls.clear(); queries.clear()
        saveAndWait()
        Assert.assertEquals(listOf("PUT /v1/clients/c/block", "GET /v1/home", "GET /v1/marked-days", "GET /v1/history", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals(listOf("period=month&filter=done&limit=20"), queries.toList())
        Assert.assertEquals(listOf("m1", "m2"), state.history.items.map { it.id })
        Assert.assertEquals("a+b==", state.history.cursor)
        Assert.assertNull(state.error)
        Assert.assertNull(state.notice)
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
        Assert.assertNull(state.workspace)
        val job = vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("m1", "m2"), state.history.items.map { it.id })
        Assert.assertEquals("a+b==", state.history.cursor)
        Assert.assertEquals(HistoryStats(2, 0, 1000), state.history.stats)
        Assert.assertEquals(0, state.bookings.monthDone)
        Assert.assertNull(state.workspace)
        Assert.assertFalse(state.history.loaded)
        releaseHome.countDown()
        until { state.workspace != null && !state.refreshing && calls.contains("GET /v1/booking-requests") }
        Assert.assertTrue(state.bookings.events.none { it.id.startsWith("m") })
        calls.clear()
        saveAndWait()
        Assert.assertEquals(0, historyGets())
        Assert.assertEquals(0, state.bookings.monthDone)
    }

    @Test fun savingANoteSendsOnePutUpdatesBothListsAndReloadsNothing() {
        start()
        load()
        calls.clear()
        var saved = false
        state.bookings.saveNote("m1", "  New note  ") { saved = true }
        until { saved && !state.busy }
        Assert.assertEquals(listOf("PUT /v1/bookings/m1/note"), calls.toList())
        Assert.assertEquals("{\"note\":\"New note\"}", bodies["PUT /v1/bookings/m1/note"])
        Assert.assertEquals("New note", state.history.items.first { it.id == "m1" }.note)
        Assert.assertEquals("", state.history.items.first { it.id == "m2" }.note)
        Assert.assertEquals("New note", state.bookings.events.first { it.id == "m1" }.note)
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/m1/note"), calls.toList())
        Assert.assertNull(state.error)
    }

    @Test fun aFailedNoteSaveChangesNothingAndShowsTheError() {
        start()
        load()
        failNote = true
        state.bookings.saveNote("m1", "New note") { Assert.fail("Not saved") }
        until { !state.busy && state.error != null }
        Assert.assertEquals("", state.history.items.first { it.id == "m1" }.note)
        Assert.assertEquals("", state.bookings.events.first { it.id == "m1" }.note)
    }

    @Test fun signOutEmptiesEverythingZeroesTheStatsAndDropsAnAnswerInFlight() {
        start()
        state.historyScreen = true
        load(HistoryPeriod.WEEK, HistoryFilter.DONE)
        Assert.assertTrue(state.history.loaded)
        holdPeriod = "week"
        val inFlight = vm.refresh()!!
        until { heldHistory.count == 0L }
        state.logout()
        until { !state.busy && !state.signedIn }
        Assert.assertTrue(state.history.items.isEmpty())
        Assert.assertNull(state.history.cursor)
        Assert.assertEquals(HistoryStats(), state.history.stats)
        Assert.assertFalse(state.history.loading)
        Assert.assertFalse(state.history.loaded)
        Assert.assertFalse(state.historyScreen)
        releaseHistory.countDown()
        until { inFlight.isCompleted }
        Assert.assertTrue("The previous account's history must not come back", state.history.items.isEmpty())
        Assert.assertEquals(HistoryStats(), state.history.stats)
        Assert.assertEquals(2, historyGets())
    }
}
