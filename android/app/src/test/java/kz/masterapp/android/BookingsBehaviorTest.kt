package kz.masterapp.android

import android.app.Application
import android.os.Looper
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kotlinx.serialization.encodeToString
import kz.masterapp.android.features.bookings.BookingsViewModel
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
 * Pins what the Bookings module does through the real session coordinator, the real store and
 * repository, and a mock server: the requests each action sends and the reload after it, banner
 * and callback order, the busy lock, failures, the client visits, the merge of Home and day answers,
 * sign-out, and the lazy wiring of the stores that refer to each other.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BookingsBehaviorTest {
    private val server = MockWebServer()
    private val store = ViewModelStore()
    private lateinit var app: AppViewModel
    private val dependencies get() = app.dependencies
    private val session get() = dependencies.session
    private lateinit var vm: BookingsViewModel
    private val master = Master("master", "+77000000001", true)
    @Volatile private var putStatus = 200
    @Volatile private var failHome = false
    /** The PUT path whose request waits for [releasePut]. */
    @Volatile private var holdPath: String? = null
    @Volatile private var homeEvents: List<Event> = emptyList()
    @Volatile private var dayEvents: List<Event> = emptyList()
    @Volatile private var visits: List<Event> = emptyList()
    /** The "METHOD /path" of a GET that waits for [releaseGet]. */
    @Volatile private var holdGet: String? = null
    /** What GET /v1/booking-requests answers. */
    @Volatile private var pendingList: List<Event> = emptyList()
    private val heldPut = CountDownLatch(1)
    private val releasePut = CountDownLatch(1)
    private val heldGet = CountDownLatch(1)
    private val releaseGet = CountDownLatch(1)
    /** "METHOD /path" in arrival order. */
    private val calls = CopyOnWriteArrayList<String>()
    /** The last body per "METHOD /path". */
    private val bodies = ConcurrentHashMap<String, String>()

    private val reload = listOf("GET /v1/home", "GET /v1/marked-days", "GET /v1/booking-requests")

    private fun event(id: String, clientId: String? = "c", daysFromToday: Long = 0, status: String = "scheduled", kind: String = "booking", note: String = "") = Event(
        id, kind, clientId = clientId, start = "${today().plusDays(daysFromToday)}T10:00:00Z", end = "${today().plusDays(daysFromToday)}T10:30:00Z",
        status = status, note = note)

    private fun start() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.requestUrl?.encodedPath == "/v1/app-config") return MockResponse().setBody("{\"update\":null}")
                val url = request.requestUrl!!
                val key = "${request.method} ${url.encodedPath}"
                calls.add(key)
                bodies[key] = request.body.readUtf8()
                if (holdGet == key) {
                    holdGet = null
                    heldGet.countDown()
                    check(releaseGet.await(10, TimeUnit.SECONDS))
                }
                val body = when {
                    key == "GET /v1/home" -> {
                        if (failHome) return MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
                        wireJson.encodeToString(HomePage(master, homeEvents, day = today().toString()))
                    }
                    key == "GET /v1/marked-days" -> "{\"days\":[]}"
                    key == "GET /v1/booking-requests" -> wireJson.encodeToString(BookingRequestPage(pendingList))
                    key.startsWith("GET /v1/days/") -> wireJson.encodeToString(DayPage(url.pathSegments.last(), dayEvents))
                    key == "GET /v1/clients/c/visits" -> wireJson.encodeToString(EventPage(visits))
                    key == "DELETE /v1/auth/session" -> "{\"ok\":true}"
                    request.method == "PUT" && url.encodedPath.startsWith("/v1/bookings/") -> {
                        if (holdPath == url.encodedPath) {
                            holdPath = null
                            heldPut.countDown()
                            check(releasePut.await(10, TimeUnit.SECONDS))
                        }
                        if (putStatus != 200) return MockResponse().setResponseCode(putStatus).setBody("{\"message\":\"Failed\"}")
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
        vm = BookingsViewModel(dependencies.bookings, dependencies.history, dependencies.clients, session)
        startupLoaded()
        calls.clear()
    }

    @After fun teardown() {
        releasePut.countDown(); releaseGet.countDown()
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

    /** Lets waiting reads poll a few times, to show that nothing more is sent. */
    private fun settle() = repeat(15) { shadowOf(Looper.getMainLooper()).idleFor(java.time.Duration.ofMillis(30)); Thread.sleep(10) }

    private fun ids() = dependencies.bookings.events.map { it.id }

    // Actions

    @Test fun cancelSendsOnePutShowsTheBannerRunsTheCallbackThenReloads() {
        homeEvents = listOf(event("a"))
        start()
        val order = mutableListOf<String>()
        vm.cancel(event("a")) { order.add("done:${session.banner?.key}") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals(listOf("PUT /v1/bookings/a/cancel") + reload, calls.toList())
        Assert.assertEquals(listOf("done:banner.appointmentCancelled"), order)
        Assert.assertNull(session.error)
        Assert.assertNull(session.notice)
    }

    @Test fun confirmSendsOnePutAndReloadsWithoutABannerOrLocalChange() {
        val pending = event("p", status = "pending")
        homeEvents = listOf(pending)
        pendingList = listOf(pending)
        start()
        until { dependencies.bookingRequests.pending.map { it.id } == listOf("p") }
        // The reload waits at Home; until it applies, the request stays in the waiting list.
        holdGet = "GET /v1/home"
        vm.confirm(pending)
        until { heldGet.count == 0L }
        Assert.assertEquals(listOf("p"), dependencies.bookingRequests.pending.map { it.id })
        pendingList = emptyList()
        releaseGet.countDown()
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals(listOf("PUT /v1/bookings/p/confirm") + reload, calls.toList())
        Assert.assertTrue(dependencies.bookingRequests.pending.isEmpty())
        Assert.assertNull(session.banner)
    }

    @Test fun noShowSendsTheFlagInTheBodyThenReloadsAndChangesNothingLocally() {
        homeEvents = listOf(event("a", daysFromToday = -2))
        start()
        val order = mutableListOf<String>()
        vm.markNoShow(event("a", daysFromToday = -2)) { order.add("done:${session.banner?.key}") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals(listOf("PUT /v1/bookings/a/attendance") + reload, calls.toList())
        Assert.assertEquals("{\"noShow\":true}", bodies["PUT /v1/bookings/a/attendance"])
        Assert.assertEquals(listOf("done:banner.noShowMarked"), order)
        // The server's answer did not change the status, and nothing was set locally.
        Assert.assertEquals("scheduled", dependencies.bookings.events.single { it.id == "a" }.status)
        calls.clear()
        vm.restoreDone(event("a", daysFromToday = -2)) { order.add("done:${session.banner?.key}") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals("{\"noShow\":false}", bodies["PUT /v1/bookings/a/attendance"])
        Assert.assertEquals("done:banner.statusChanged", order.last())
    }

    @Test fun amountSendsMinorUnitsThenReloadsAndATypedBackCostResets() {
        val done = event("a", daysFromToday = -2).copy(services = listOf(Service("s", "Cut", 60, 700_000)))
        homeEvents = listOf(done)
        start()
        val order = mutableListOf<String>()
        vm.saveAmount(done, 550_000) { order.add("closed:${session.banner?.key}") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals(listOf("PUT /v1/bookings/a/amount") + reload, calls.toList())
        Assert.assertEquals("{\"amountMinor\":550000}", bodies["PUT /v1/bookings/a/amount"])
        Assert.assertEquals(listOf("closed:null"), order)
        Assert.assertEquals("banner.amountSaved", session.banner?.key)
        session.banner = null
        // The calculated cost typed back resets the amount, so the visit is not marked as changed.
        calls.clear()
        vm.saveAmount(done.copy(finalMinor = 550_000), 700_000) { order.add("closed") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals("{\"amountMinor\":null}", bodies["PUT /v1/bookings/a/amount"])
        session.banner = null
        // An unchanged amount closes without a request.
        calls.clear()
        vm.saveAmount(done, 700_000) { order.add("unchanged") }
        Assert.assertEquals("unchanged", order.last())
        Assert.assertTrue(calls.isEmpty())
    }

    @Test fun refusedAmountKeepsTheEditorOpen() {
        val done = event("a", daysFromToday = -2)
        homeEvents = listOf(done)
        start()
        putStatus = 409
        var closed = false
        vm.saveAmount(done, 100_000) { closed = true }
        until { !session.busy && session.error != null }
        Assert.assertFalse(closed)
        Assert.assertEquals(listOf("PUT /v1/bookings/a/amount"), calls.toList())
        session.error = null
    }

    @Test fun restoreSendsOnePutShowsTheBannerAndReloads() {
        homeEvents = listOf(event("a", daysFromToday = 1, status = "cancelled"))
        start()
        val order = mutableListOf<String>()
        vm.restore(event("a", daysFromToday = 1, status = "cancelled")) { order.add("done:${session.banner?.key}") }
        until { !session.busy && calls.size == 4 }
        Assert.assertEquals(listOf("PUT /v1/bookings/a/restore") + reload, calls.toList())
        Assert.assertEquals(listOf("done:banner.appointmentRestored"), order)
    }

    @Test fun aNoteIsTrimmedSentOnceShownInTheListAtOnceAndFollowedByNoReload() {
        homeEvents = listOf(event("a"), event("b"))
        start()
        var closedAt: String? = "unset"
        vm.saveNote(event("a"), "  New note  ", removed = false) { closedAt = session.banner?.key }
        until { closedAt != "unset" && !session.busy }
        Assert.assertEquals(listOf("PUT /v1/bookings/a/note"), calls.toList())
        Assert.assertEquals("{\"note\":\"New note\"}", bodies["PUT /v1/bookings/a/note"])
        Assert.assertEquals("New note", dependencies.bookings.events.first { it.id == "a" }.note)
        Assert.assertEquals("", dependencies.bookings.events.first { it.id == "b" }.note)
        // The banner follows the close.
        Assert.assertNull(closedAt)
        Assert.assertEquals("banner.noteSaved", session.banner?.key)
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/a/note"), calls.toList())
    }

    @Test fun aFailedNoteChangesNothingAndShowsTheError() {
        homeEvents = listOf(event("a"))
        start()
        putStatus = 500
        vm.saveNote(event("a"), "New note", removed = false) { Assert.fail("Not saved") }
        until { !session.busy && session.error != null }
        Assert.assertEquals("", dependencies.bookings.events.single().note)
        Assert.assertEquals(listOf("PUT /v1/bookings/a/note"), calls.toList())
    }

    // Busy lock and failures

    @Test fun anActionWhileAnotherSaveRunsIsIgnoredAndItsCallbackNeverRuns() {
        homeEvents = listOf(event("a"), event("b", daysFromToday = 1, status = "cancelled"))
        start()
        holdPath = "/v1/bookings/a/cancel"
        vm.cancel(event("a")) {}
        until { heldPut.count == 0L }
        Assert.assertTrue(vm.busy)
        vm.restore(event("b", daysFromToday = 1, status = "cancelled")) { Assert.fail("Ignored") }
        vm.confirm(event("b"))
        releasePut.countDown()
        until { !session.busy && calls.size == 4 }
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/a/cancel") + reload, calls.toList())
    }

    @Test fun aFailedPutRunsNoCallbackAndSendsNoReload() {
        homeEvents = listOf(event("a"))
        start()
        putStatus = 500
        vm.cancel(event("a")) { Assert.fail("Not saved") }
        until { !session.busy && session.error != null }
        settle()
        Assert.assertEquals(listOf("PUT /v1/bookings/a/cancel"), calls.toList())
        Assert.assertNull(session.banner)
        Assert.assertTrue(session.signedIn)
    }

    @Test fun anUnauthorizedPutSignsOutAndEmptiesTheList() {
        homeEvents = listOf(event("a"))
        start()
        dependencies.bookings.setMonthDone(5)
        putStatus = 401
        vm.cancel(event("a")) {}
        until { !session.busy && !session.signedIn }
        Assert.assertNull(session.workspace)
        Assert.assertTrue(dependencies.bookings.events.isEmpty())
        Assert.assertEquals(0, dependencies.bookings.monthDone)
    }

    @Test fun aReloadThatFailsAfterASavedPutShowsTheNotice() {
        homeEvents = listOf(event("a"))
        start()
        failHome = true
        val order = mutableListOf<String>()
        vm.cancel(event("a")) { order.add("done") }
        until { !session.busy && session.notice != null }
        Assert.assertEquals(listOf("done"), order)
        Assert.assertEquals("backend.savedRefreshFailed", session.notice)
    }

    @Test fun withoutAnApiASaveShowsTheServerError() {
        val application = ApplicationProvider.getApplicationContext<Application>()
        val offline = AppViewModel(application, MemorySessionStore(), "").dependencies
        Assert.assertNull(offline.session.api)
        offline.session.error = null
        offline.bookings.cancel("a") { Assert.fail("Not saved") }
        Assert.assertEquals("android.serverInvalid", offline.session.error?.key)
        Assert.assertNull(offline.bookings.loadClientVisits("c"))
    }

    // Client visits

    @Test fun visitsReplaceOnlyThatClientsBookingsAndAreNotDeduplicated() {
        homeEvents = listOf(event("a"), event("br", kind = "break"), event("d", clientId = "d"))
        visits = listOf(event("v", daysFromToday = -5), event("v", daysFromToday = -5))
        start()
        val job = dependencies.bookings.loadClientVisits("c")!!
        until { job.isCompleted }
        Assert.assertEquals(listOf("GET /v1/clients/c/visits"), calls.toList())
        Assert.assertEquals(listOf("br", "d", "v", "v"), ids())
        Assert.assertNull(session.error)
    }

    @Test fun visitsWaitForARunningSave() {
        homeEvents = listOf(event("a"))
        visits = listOf(event("v", daysFromToday = -5))
        start()
        holdPath = "/v1/bookings/a/cancel"
        vm.cancel(event("a")) {}
        until { heldPut.count == 0L }
        val job = dependencies.bookings.loadClientVisits("c")!!
        settle()
        Assert.assertFalse(calls.contains("GET /v1/clients/c/visits"))
        releasePut.countDown()
        until { job.isCompleted && !session.busy }
        Assert.assertEquals("PUT /v1/bookings/a/cancel", calls.first())
        Assert.assertTrue(calls.indexOf("GET /v1/clients/c/visits") > calls.indexOf("PUT /v1/bookings/a/cancel"))
    }

    @Test fun visitsAreIgnoredBeforeTheFirstHomeAnswer() {
        visits = listOf(event("v"))
        start()
        dependencies.bookings.reset()
        val job = dependencies.bookings.loadClientVisits("c")!!
        until { job.isCompleted }
        Assert.assertTrue(dependencies.bookings.events.isEmpty())
    }

    @Test fun aVisitsFailureGoesToTheSharedError() {
        start()
        visits = emptyList()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = MockResponse().setResponseCode(500).setBody("{\"message\":\"Failed\"}")
        }
        val job = dependencies.bookings.loadClientVisits("c")!!
        until { job.isCompleted }
        Assert.assertNotNull(session.error)
    }

    // Merging

    @Test fun aHomeAnswerKeepsThatDaysCancelledNoShowAndPendingRowsAndOtherDays() {
        homeEvents = listOf(event("keep-cancelled", status = "cancelled"), event("keep-no-show", status = "no_show"),
            event("keep-pending", status = "pending"), event("other-day", daysFromToday = 1), event("old"), event("old-break", kind = "break"))
        start()
        homeEvents = listOf(event("new"))
        vm.cancel(event("zzz")) {}
        until { !session.busy && calls.contains("GET /v1/booking-requests") }
        Assert.assertEquals(setOf("new", "keep-cancelled", "keep-no-show", "keep-pending", "other-day"), ids().toSet())
    }

    @Test fun aDayAnswerKeepsCancelledAndNoShowRowsAndOtherDaysButDropsAMissingPendingRow() {
        val day = today().plusDays(3)
        homeEvents = listOf(event("home"))
        start()
        dependencies.bookings.applyHome(today().toString(), listOf(
            event("cancelled", daysFromToday = 3, status = "cancelled"), event("no-show", daysFromToday = 3, status = "no_show"),
            event("pending", daysFromToday = 3, status = "pending"), event("scheduled", daysFromToday = 3), event("home")))
        dayEvents = listOf(event("fresh", daysFromToday = 3))
        session.refresh(day.toString())
        until { !session.refreshing && ids().contains("fresh") }
        Assert.assertEquals(setOf("home", "cancelled", "no-show", "fresh"), ids().toSet())
    }

    // Sign-out

    @Test fun aVisitsAnswerThatArrivesAfterSignOutIsDropped() {
        homeEvents = listOf(event("a"))
        visits = listOf(event("v", daysFromToday = -5))
        start()
        holdGet = "GET /v1/clients/c/visits"
        val job = dependencies.bookings.loadClientVisits("c")!!
        until { heldGet.count == 0L }
        session.logout()
        until { !session.signedIn && !session.busy }
        releaseGet.countDown()
        until { job.isCompleted }
        Assert.assertTrue(dependencies.bookings.events.isEmpty())
        Assert.assertFalse(dependencies.bookings.loaded)
    }

    @Test fun signOutEmptiesTheListAndTheMonthCount() {
        homeEvents = listOf(event("a"))
        start()
        dependencies.bookings.setMonthDone(5)
        Assert.assertEquals(listOf("a"), ids())
        session.logout()
        until { !session.signedIn && !session.busy }
        Assert.assertTrue(dependencies.bookings.events.isEmpty())
        Assert.assertEquals(0, dependencies.bookings.monthDone)
        Assert.assertFalse(dependencies.bookings.loaded)
    }

    // Wiring

    @Test fun theStoresThatReferToEachOtherBuildInAnyOrder() {
        val application = ApplicationProvider.getApplicationContext<Application>()
        val first = AppViewModel(application, MemorySessionStore(), "").dependencies
        val second = AppViewModel(application, MemorySessionStore(), "").dependencies
        val third = AppViewModel(application, MemorySessionStore(), "").dependencies
        Assert.assertNotNull(first.history)
        Assert.assertNotNull(first.bookings)
        Assert.assertNotNull(first.bookingSettings)
        Assert.assertNotNull(second.bookings)
        Assert.assertNotNull(second.bookingSettings)
        Assert.assertNotNull(second.history)
        Assert.assertNotNull(third.bookingSettings)
        Assert.assertNotNull(third.history)
        Assert.assertNotNull(third.bookings)
    }
}
