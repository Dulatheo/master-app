package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kz.masterapp.android.features.notifications.NotificationsViewModel
import kz.masterapp.android.support.notification
import kz.masterapp.android.support.requestEvent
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
import java.util.concurrent.LinkedBlockingQueue
import java.util.concurrent.TimeUnit

/**
 * Pins what the Notifications module does through the real session coordinator, the real store and
 * repository, and a mock server: Home's waiting list and its decisions, the feed and its paging, the
 * decisions on feed rows, the busy lock, and the sign-out races. Quirks that differ from iOS are pinned
 * on purpose (see "Known differences from iOS" in docs/architecture.md).
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationsBehaviorTest {
    /** Holds a request after it arrives, until released. */
    private class Gate {
        val held = CountDownLatch(1)
        val release = CountDownLatch(1)
        fun pass() {
            held.countDown()
            check(release.await(10, TimeUnit.SECONDS))
        }
    }

    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private lateinit var vm: NotificationsViewModel
    private val master = Master("master", "+77000000001", true)
    /** Requests the server has accepted a decision for; they leave the waiting list. */
    @Volatile private var decided = setOf<String>()
    /** The waiting list for the n-th `GET booking-requests` (1-based). */
    @Volatile private var pendingFor: (Int) -> List<Event> = { listOf(requestEvent("e1"), requestEvent("e2")).filterNot { it.id in decided } }
    @Volatile private var feedFor: (String, String?) -> NotificationPage = { _, _ -> NotificationPage() }
    @Volatile private var feedStatus: Int? = null
    @Volatile private var putStatus: Int? = null
    /** Each request of that kind takes the next gate, if there is one. */
    private val requestGates = LinkedBlockingQueue<Gate>()
    private val feedGates = LinkedBlockingQueue<Gate>()
    private val putGates = LinkedBlockingQueue<Gate>()
    /** Every gate a test made, so teardown can release the ones a request is holding. */
    private val created = CopyOnWriteArrayList<Gate>()
    private val requestArrivals = java.util.concurrent.atomic.AtomicInteger()
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The raw query of every feed request. */
    private val feedQueries = CopyOnWriteArrayList<String>()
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
                    key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    key == "GET /v1/booking-requests" -> {
                        val snapshot = wireJson.encodeToString(BookingRequestPage(pendingFor(requestArrivals.incrementAndGet())))
                        requestGates.poll()?.pass()
                        snapshot
                    }
                    key == "GET /v1/notifications" -> {
                        feedQueries.add(url.encodedQuery.orEmpty())
                        val failing = feedStatus
                        val snapshot = wireJson.encodeToString(feedFor(url.queryParameter("filter")!!, url.queryParameter("cursor")))
                        feedGates.poll()?.pass()
                        failing?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        snapshot
                    }
                    request.method == "PUT" && Regex("/v1/bookings/[^/]+/(confirm|cancel)").matches(url.encodedPath) -> {
                        putGates.poll()?.pass()
                        putStatus?.let { return MockResponse().setResponseCode(it).setBody("{\"message\":\"Failed\"}") }
                        decided = decided + url.encodedPathSegments[2]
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
        vm = NotificationsViewModel(dependencies.bookingRequests, dependencies.bookingSettings, dependencies.bookings, dependencies.schedule, session)
        // The first refresh also loads the waiting list; wait until that load has finished, so no test joins it.
        until { session.workspace != null && !session.refreshing && requests.pending.size == 2 }
        calls.clear()
        requestArrivals.set(0)
    }

    @After fun teardown() {
        // A gate a request already took off its queue is held by a server thread; release every gate made.
        created.forEach { it.release.countDown() }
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
        Assert.fail("Timed out; error=${session.error?.message}")
    }

    /** Lets waiting reads poll a few times, to show that nothing is sent. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private val requests get() = dependencies.bookingRequests

    private fun gated(queue: LinkedBlockingQueue<Gate>): Gate = Gate().also { queue.add(it); created.add(it) }

    private fun ids(list: List<Event>) = list.map { it.id }
    private fun feedIds() = requests.items.map { it.id }
    private fun feedCalls() = calls.count { it == "GET /v1/notifications" }
    private fun reloaded() = until { !session.busy && calls.contains("GET /v1/booking-requests") }

    private fun loadPending() {
        val job = requests.load()!!
        until { job.isCompleted }
        calls.clear()
    }

    private fun loadFeed(filter: String = "all", reset: Boolean = true) {
        val job = requests.loadFeed(filter, reset)!!
        until { job.isCompleted }
    }

    /** What any request answered with 401 does: the session is gone and the master is signed out. */
    private fun expireSession() {
        session.api!!.clearSession()
        session.fail(ApiFailure(401, "backend.sessionExpired"))
    }

    private fun feedOf(vararg rows: MasterNotification, next: String? = null, unread: Int = 0, pending: Int = 0) =
        NotificationPage(rows.toList(), next, unread, pending)

    // Pending requests (Home)

    @Test fun aLoadWhileOneRunsJoinsItAndSendsOneRequest() {
        val gate = gated(requestGates)
        val first = requests.load()!!
        until { gate.held.count == 0L }
        val second = requests.load()
        Assert.assertSame(first, second)
        gate.release.countDown()
        until { first.isCompleted }
        Assert.assertEquals(1, calls.count { it == "GET /v1/booking-requests" })
        Assert.assertEquals(listOf("e1", "e2"), ids(requests.pending))
    }

    @Test fun aLoadStartedDuringASaveIsSentOnlyAfterTheSaveCompletes() {
        val gate = gated(putGates)
        requests.decline("e1") {}
        until { gate.held.count == 0L }
        val job = requests.load()!!
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/cancel"), calls.toList())
        gate.release.countDown()
        until { job.isCompleted && !session.busy }
        Assert.assertTrue(calls.contains("GET /v1/booking-requests"))
        Assert.assertEquals(listOf("e2"), ids(requests.pending))
    }

    @Test fun anAnswerThatLandsAfterAHomeDecisionsDropIsDropped() {
        // Arrivals: 1 the load (held), 2 the reload of the confirm, 3 the load's retry after the save.
        pendingFor = { n -> when (n) { 1 -> listOf(requestEvent("e1"), requestEvent("e2")); 2 -> listOf(requestEvent("e2")); else -> listOf(requestEvent("e2"), requestEvent("late")) } }
        val gate = gated(requestGates)
        val job = requests.load()!!
        until { gate.held.count == 0L }
        requests.confirm("e1") {}
        until { !session.busy && ids(requests.pending) == listOf("e2") }
        gate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(3, requestArrivals.get())
        Assert.assertEquals("The retried answer was requested before the drop", listOf("e2"), ids(requests.pending))
    }

    @Test fun homeConfirmAndDeclineSendTheRequestThenDropRunTheCallbackAndReload() {
        loadPending()
        val order = mutableListOf<String>()
        requests.confirm("e1") { order.add("callback:" + ids(requests.pending)); session.showBanner("banner.requestConfirmed"); order.add("banner:" + session.banner?.key) }
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/confirm", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals(listOf("callback:[e2]", "banner:banner.requestConfirmed"), order)
        calls.clear()
        requests.decline("e2") { order.add("callback:" + ids(requests.pending)) }
        until { !session.busy && calls.count { it == "GET /v1/booking-requests" } == 1 }
        Assert.assertEquals(listOf("PUT /v1/bookings/e2/cancel", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals("callback:[]", order.last())
        Assert.assertNull(session.notice)
    }

    @Test fun homeViewModelShowsTheBannerAfterTheCallbackForConfirmAndDecline() {
        loadPending()
        Assert.assertEquals(listOf("e1", "e2"), vm.pending.map { it.id })
        val order = mutableListOf<String>()
        vm.confirmPending(vm.pending.first { it.id == "e1" }) { order.add("callback:" + session.banner?.key) }
        reloaded()
        Assert.assertEquals(listOf("callback:null"), order)
        Assert.assertEquals("banner.requestConfirmed", session.banner?.key)
        calls.clear()
        session.banner = null
        vm.declinePending(vm.pending.first { it.id == "e2" }) { order.add("callback:" + session.banner?.key) }
        until { !session.busy && calls.count { it == "GET /v1/booking-requests" } == 1 }
        Assert.assertEquals("callback:null", order.last())
        Assert.assertEquals("banner.requestDeclined", session.banner?.key)
    }

    @Test fun aDecisionIsIgnoredWhileAnotherSaveRuns() {
        loadPending()
        val gate = gated(putGates)
        requests.confirm("e1") {}
        until { gate.held.count == 0L }
        Assert.assertTrue(session.busy)
        var ran = false
        requests.decline("e2") { ran = true }
        gate.release.countDown()
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/confirm"), calls.filter { it.startsWith("PUT") })
        Assert.assertFalse(ran)
    }

    @Test fun aFailedReloadAfterADecisionShowsTheSavedNotice() {
        loadPending()
        // The decision itself succeeds; the home read of the reload fails.
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse =
                if (request.requestUrl!!.encodedPath == "/v1/home") MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                else MockResponse().setBody("{\"ok\":true}")
        }
        requests.confirm("e1") {}
        until { !session.busy && session.notice != null }
        Assert.assertEquals("backend.savedRefreshFailed", session.notice)
    }

    @Test fun refreshReadsTheWaitingListAtTheEnd() {
        pendingFor = { listOf(requestEvent("fresh")) }
        session.refresh()
        until { !session.refreshing && ids(requests.pending) == listOf("fresh") }
        Assert.assertEquals(listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
    }

    @Test fun aFailedPendingLoadKeepsTheListAndShowsTheError() {
        loadPending()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
        }
        val job = requests.load()!!
        until { job.isCompleted }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("e1", "e2"), ids(requests.pending))
    }

    // Feed

    @Test fun aSameFilterResetKeepsTheRowsAndAFilterChangeClearsThem() {
        feedFor = { _, _ -> feedOf(notification("a"), notification("b"), next = "b", unread = 1) }
        loadFeed("all")
        Assert.assertEquals(listOf("a", "b"), feedIds())
        val same = gated(feedGates)
        val job = requests.loadFeed("all")!!
        until { same.held.count == 0L }
        Assert.assertEquals(listOf("a", "b"), feedIds())
        Assert.assertTrue(requests.loaded)
        Assert.assertTrue(requests.loading)
        same.release.countDown()
        until { job.isCompleted }
        val other = gated(feedGates)
        val changed = requests.loadFeed("requests")!!
        until { other.held.count == 0L }
        Assert.assertTrue(requests.items.isEmpty())
        Assert.assertNull(requests.cursor)
        Assert.assertFalse(requests.loaded)
        other.release.countDown()
        until { changed.isCompleted }
        Assert.assertTrue(requests.loaded)
    }

    @Test fun aFilterChangedMidFlightDropsTheOlderAnswerAndLoadingStaysUntilTheNewerOne() {
        feedFor = { filter, _ -> if (filter == "all") feedOf(notification("old")) else feedOf(notification("new"), unread = 4, pending = 2) }
        val older = gated(feedGates)
        val newer = gated(feedGates)
        val first = requests.loadFeed("all")!!
        until { older.held.count == 0L }
        val second = requests.loadFeed("requests")!!
        until { newer.held.count == 0L }
        older.release.countDown()
        until { first.isCompleted }
        Assert.assertTrue(requests.items.isEmpty())
        Assert.assertTrue(requests.loading)
        Assert.assertFalse(requests.loaded)
        newer.release.countDown()
        until { second.isCompleted }
        Assert.assertEquals(listOf("new"), feedIds())
        Assert.assertEquals(2, requests.pendingCount)
        Assert.assertEquals(4, requests.unreadCount)
        Assert.assertFalse(requests.loading)
    }

    @Test fun moreAppendsWithTheOldRowWinningAndTheCursorIsUrlEncoded() {
        feedFor = { _, cursor ->
            if (cursor == null) feedOf(notification("a"), notification("b", readAt = "old"), next = "n 2&x", unread = 3, pending = 2)
            else feedOf(notification("b"), notification("c"), unread = 1, pending = 1)
        }
        loadFeed("all")
        loadFeed("all", reset = false)
        Assert.assertEquals(listOf("filter=all&limit=20&confirmations=1", "filter=all&limit=20&confirmations=1&cursor=n+2%26x"), feedQueries.toList())
        Assert.assertEquals(listOf("a", "b", "c"), feedIds())
        Assert.assertEquals("old", requests.items[1].readAt)
        Assert.assertNull(requests.cursor)
        Assert.assertEquals(1, requests.unreadCount)
        Assert.assertEquals(1, requests.pendingCount)
    }

    @Test fun moreIsIgnoredWithoutACursorAndWhileLoading() {
        feedFor = { _, _ -> feedOf(notification("a")) }
        loadFeed("all")
        Assert.assertNull(requests.loadFeed("all", reset = false))
        feedFor = { _, _ -> feedOf(notification("a"), next = "a") }
        loadFeed("all")
        val gate = gated(feedGates)
        val job = requests.loadFeed("all")!!
        until { gate.held.count == 0L }
        Assert.assertNull(requests.loadFeed("all", reset = false))
        gate.release.countDown()
        until { job.isCompleted }
        Assert.assertEquals(3, feedCalls())
    }

    @Test fun theFeedDoesNotWaitForASaveAndIsNotARead() {
        val gate = gated(putGates)
        requests.decline("e1") {}
        until { gate.held.count == 0L }
        feedFor = { _, _ -> feedOf(notification("a")) }
        val job = requests.loadFeed("all")!!
        until { job.isCompleted }
        Assert.assertTrue(session.busy)
        Assert.assertEquals(listOf("a"), feedIds())
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/cancel", "GET /v1/notifications"), calls.toList())
    }

    @Test fun aFailedFeedLoadShowsTheErrorAndKeepsTheRows() {
        feedFor = { _, _ -> feedOf(notification("a")) }
        loadFeed("all")
        feedStatus = 500
        val job = requests.loadFeed("all")!!
        until { job.isCompleted }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("a"), feedIds())
        Assert.assertFalse(requests.loading)
    }

    @Test fun aSupersededFeedErrorIsStillReported() {
        feedFor = { _, _ -> feedOf(notification("a")) }
        feedStatus = 500
        val gate = gated(feedGates)
        val older = requests.loadFeed("all")!!
        until { gate.held.count == 0L }
        feedStatus = null
        loadFeed("all")
        Assert.assertNull(session.error)
        gate.release.countDown()
        until { older.isCompleted }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("a"), feedIds())
        Assert.assertFalse(requests.loading)
    }

    // Decisions on feed rows

    @Test fun confirmingARowChangesItAndTheCountFirstSendsTheRequestShowsTheBannerAndReloads() {
        val row = notification("n1", requestEvent("e1", client = "Aigul"))
        feedFor = { _, _ -> feedOf(row, unread = 1, pending = 1) }
        loadFeed("all")
        calls.clear()
        vm.respond(row, true)
        Assert.assertEquals("scheduled", requests.items.single().event.status)
        Assert.assertEquals(0, requests.pendingCount)
        until { !session.busy && session.banner != null && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/confirm", "GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests"), calls.toList())
        Assert.assertEquals("notifications.confirmedToast", session.banner!!.key)
        Assert.assertEquals(listOf<Any>("Aigul"), session.banner!!.args)
    }

    @Test fun decliningARowSendsTheCancelRequestAndShowsTheBannerWithoutArguments() {
        val row = notification("n1", requestEvent("e1"))
        feedFor = { _, _ -> feedOf(row, pending = 3) }
        loadFeed("all")
        calls.clear()
        vm.respond(row, false)
        Assert.assertEquals("cancelled", requests.items.single().event.status)
        Assert.assertEquals(2, requests.pendingCount)
        until { !session.busy && session.banner != null && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals("PUT /v1/bookings/e1/cancel", calls.first())
        Assert.assertEquals("notifications.declinedToast", session.banner!!.key)
        Assert.assertEquals(emptyList<Any>(), session.banner!!.args)
    }

    @Test fun theRowChangesEvenWhenTheSaveIsIgnoredBecauseAnotherRuns() {
        val row = notification("n1", requestEvent("e1"))
        feedFor = { _, _ -> feedOf(row, pending = 1) }
        loadFeed("all")
        calls.clear()
        val gate = gated(putGates)
        requests.confirm("other") {}
        until { gate.held.count == 0L }
        vm.respond(row, true)
        Assert.assertEquals("scheduled", requests.items.single().event.status)
        Assert.assertEquals(0, requests.pendingCount)
        gate.release.countDown()
        reloaded()
        Assert.assertEquals(listOf("PUT /v1/bookings/other/confirm"), calls.filter { it.startsWith("PUT") })
        Assert.assertNull(session.banner)
    }

    @Test fun aFailedDecisionShowsTheErrorWithoutBannerOrReloadAndIsNotRolledBack() {
        val row = notification("n1", requestEvent("e1"))
        feedFor = { _, _ -> feedOf(row, pending = 1) }
        loadFeed("all")
        calls.clear()
        putStatus = 500
        vm.respond(row, true)
        until { session.error != null && !session.busy }
        Assert.assertEquals(500, session.error!!.status)
        Assert.assertEquals(listOf("PUT /v1/bookings/e1/confirm"), calls.toList())
        Assert.assertNull(session.banner)
        Assert.assertEquals("scheduled", requests.items.single().event.status)
        Assert.assertEquals(0, requests.pendingCount)
    }

    @Test fun aDecisionDoesNotRemoveTheRowFromHomesListAndTheReloadDoesNotReadTheFeed() {
        val row = notification("n1", requestEvent("e1"))
        feedFor = { _, _ -> feedOf(row, pending = 1) }
        loadFeed("all")
        val gate = gated(putGates)
        vm.respond(row, true)
        until { gate.held.count == 0L }
        Assert.assertEquals("Home's list is untouched until the reload", listOf("e1", "e2"), ids(requests.pending))
        gate.release.countDown()
        reloaded()
        // The screen reloads the feed when the workspace changes (an effect keyed on it); the store does not.
        Assert.assertEquals(1, feedCalls())
        Assert.assertEquals(listOf("e2"), ids(requests.pending))
    }

    // Sign-out

    @Test fun aSuccessfulLogoutClearsTheStateDropsAFeedAnswerInFlightAndLeavesLoadingSet() {
        loadPending()
        feedFor = { _, _ -> feedOf(notification("a"), next = "a", unread = 2, pending = 1) }
        loadFeed("all")
        Assert.assertTrue(requests.hasUnread)
        val gate = gated(feedGates)
        val job = requests.loadFeed("all")!!
        until { gate.held.count == 0L }
        session.logout()
        until { !session.busy && !session.signedIn }
        Assert.assertTrue(requests.items.isEmpty())
        Assert.assertNull(requests.cursor)
        Assert.assertEquals(0, requests.unreadCount)
        Assert.assertFalse(requests.hasUnread)
        Assert.assertEquals(0, requests.pendingCount)
        Assert.assertTrue(requests.pending.isEmpty())
        Assert.assertFalse(requests.loaded)
        gate.release.countDown()
        until { job.isCompleted }
        Assert.assertTrue("The previous account's feed must not come back", requests.items.isEmpty())
        Assert.assertFalse(requests.loaded)
        Assert.assertTrue("A load in flight at logout leaves loading set", requests.loading)
    }

    @Test fun anUnauthorizedSignOutLeavesTheFeedTheCountsAndTheWaitingListInMemory() {
        loadPending()
        feedFor = { _, _ -> feedOf(notification("a"), unread = 2, pending = 1) }
        loadFeed("all")
        expireSession()
        Assert.assertFalse(session.signedIn)
        Assert.assertEquals(listOf("a"), feedIds())
        Assert.assertTrue(requests.hasUnread)
        Assert.assertEquals(1, requests.pendingCount)
        Assert.assertEquals(listOf("e1", "e2"), ids(requests.pending))
        Assert.assertTrue(requests.loaded)
    }
}
