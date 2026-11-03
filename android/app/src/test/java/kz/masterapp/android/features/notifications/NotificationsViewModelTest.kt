package kz.masterapp.android.features.notifications

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.shared.BookingRequestsStore
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.android.support.FakeBookingSettingsRepository
import kz.masterapp.android.support.FakeBookingsRepository
import kz.masterapp.android.support.FakeMarkedDaysCache
import kz.masterapp.android.support.FakeScheduleRepository
import kz.masterapp.android.support.FakeNotificationsRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.android.support.notification
import kz.masterapp.android.support.requestEvent
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: what the screen reads, which repository call each action
 * makes and what the store applies. Request order, the busy lock, the reload and the sign-out races are
 * pinned in `NotificationsBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NotificationsViewModelTest {
    private val repository = FakeNotificationsRepository()
    private val settingsRepository = FakeBookingSettingsRepository()
    private val requests = FakeRequestCoordinator()
    private lateinit var store: BookingRequestsStore
    private lateinit var settings: BookingSettingsStore
    private lateinit var bookings: BookingsStore
    private lateinit var schedule: ScheduleStore
    private lateinit var vm: NotificationsViewModel

    @Before fun setup() {
        store = BookingRequestsStore(requests, repository)
        settings = BookingSettingsStore(requests, settingsRepository) {}
        bookings = BookingsStore(requests, FakeBookingsRepository()) { _, _ -> }
        schedule = ScheduleStore(requests, FakeScheduleRepository(), bookings, { null }, FakeMarkedDaysCache())
        vm = NotificationsViewModel(store, settings, bookings, schedule, requests)
    }

    private fun page(vararg ids: String, next: String? = null, unread: Int = 0, pending: Int = 0) =
        NotificationPage(ids.map { notification(it) }, next, unread, pending)

    @Test fun homesWaitingListIsSortedByStartAndLoadedByLoadPending() {
        val later = requestEvent("later").copy(start = startAt(java.time.LocalDate.of(2031, 3, 4), 600))
        val earlier = requestEvent("earlier").copy(start = startAt(java.time.LocalDate.of(2031, 3, 3), 600))
        repository.pending = listOf(later, earlier)
        vm.loadPending()
        assertEquals(listOf("earlier", "later"), vm.pending.map { it.id })
    }

    @Test fun confirmingAWaitingRequestRunsTheCallbackThenShowsTheBanner() {
        val request = requestEvent("r1")
        repository.pending = listOf(request)
        vm.loadPending()
        val order = mutableListOf<String>()
        vm.confirmPending(request) { order.add("callback:${requests.banners.size}") }
        assertEquals(listOf("callback:0"), order)
        assertEquals(listOf("banner.requestConfirmed"), requests.banners)
        assertTrue(repository.calls.contains("confirm:r1"))
        assertTrue(vm.pending.isEmpty())
    }

    @Test fun decliningAWaitingRequestRunsTheCallbackThenShowsTheBanner() {
        val request = requestEvent("r1")
        repository.pending = listOf(request)
        vm.loadPending()
        val order = mutableListOf<String>()
        vm.declinePending(request) { order.add("callback:${requests.banners.size}") }
        assertEquals(listOf("callback:0"), order)
        assertEquals(listOf("banner.requestDeclined"), requests.banners)
        assertTrue(repository.calls.contains("decline:r1"))
    }

    @Test fun aWaitingRequestIsNotDecidedWhileASaveRuns() {
        val request = requestEvent("r1")
        repository.pending = listOf(request)
        vm.loadPending()
        requests.busy = true
        vm.confirmPending(request)
        assertFalse(repository.calls.contains("confirm:r1"))
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun theUnreadDotFollowsTheFeedsCount() {
        assertFalse(vm.hasUnread)
        repository.feedFor = { _, _ -> page("n1", unread = 2) }
        vm.load("all")
        assertTrue(vm.hasUnread)
    }

    @Test fun autoConfirmFollowsThePageAndAppearLoadsIt() {
        assertFalse(vm.autoConfirm)
        settingsRepository.page = BookingPage("slug", autoConfirm = true)
        vm.appear()
        assertEquals(listOf("page"), settingsRepository.calls)
        assertTrue(vm.autoConfirm)
        assertEquals(settings.page, vm.bookingPage)
    }

    @Test fun busyIsForwardedFromTheCoordinator() {
        assertFalse(vm.busy)
        requests.busy = true
        assertTrue(vm.busy)
    }

    @Test fun loadingReplacesTheFeedAndSetsTheCounts() {
        repository.feedFor = { _, _ -> page("a", "b", next = "b", unread = 2, pending = 1) }
        vm.load("all")
        assertEquals(listOf("feed:all:-"), repository.calls)
        assertEquals(listOf("a", "b"), vm.items.map { it.id })
        assertEquals("b", vm.cursor)
        assertEquals(1, vm.pendingCount)
        assertEquals(2, store.unreadCount)
        assertTrue(store.hasUnread)
        assertTrue(vm.loaded)
        assertFalse(vm.loading)
    }

    @Test fun loadingMoreAppendsWithoutDuplicatesAndTheOldRowWins() {
        repository.feedFor = { _, cursor ->
            if (cursor == null) NotificationPage(listOf(notification("a"), notification("b", readAt = "old")), "b")
            else NotificationPage(listOf(notification("b"), notification("c")), null)
        }
        vm.load("all")
        vm.loadMore("all")
        assertEquals(listOf("feed:all:-", "feed:all:b"), repository.calls)
        assertEquals(listOf("a", "b", "c"), vm.items.map { it.id })
        assertEquals("old", vm.items[1].readAt)
        assertNull(vm.cursor)
    }

    @Test fun loadingMoreWithoutACursorOrWhileLoadingSendsNothing() {
        repository.feedFor = { _, _ -> page("a") }
        vm.load("all")
        vm.loadMore("all")
        assertEquals(1, repository.calls.size)
        repository.feedFor = { _, _ -> page("a", next = "a") }
        vm.load("all")
        repository.gate = CompletableDeferred()
        vm.load("all")
        assertTrue(vm.loading)
        vm.loadMore("all")
        assertEquals(3, repository.calls.size)
    }

    @Test fun aFilterChangeClearsTheRowsButASameFilterReloadKeepsThem() {
        repository.feedFor = { _, _ -> page("a", next = "a") }
        vm.load("all")
        repository.gate = CompletableDeferred()
        vm.load("all")
        assertEquals(listOf("a"), vm.items.map { it.id })
        assertTrue(vm.loaded)
        repository.gate = CompletableDeferred()
        vm.load("requests")
        assertTrue(vm.items.isEmpty())
        assertNull(vm.cursor)
        assertFalse(vm.loaded)
    }

    @Test fun aFailedLoadIsReportedAndKeepsTheRows() {
        repository.feedFor = { _, _ -> page("a") }
        vm.load("all")
        repository.fails = true
        vm.load("all")
        assertEquals(1, requests.reported.size)
        assertEquals(listOf("a"), vm.items.map { it.id })
        assertFalse(vm.loading)
    }

    @Test fun confirmingSendsTheCallChangesTheRowAndShowsTheBannerWithTheClientName() {
        val row = notification("n1", requestEvent("e1", client = "Aigul"))
        repository.feedFor = { _, _ -> NotificationPage(listOf(row), null, 1, 1) }
        vm.load("all")
        vm.respond(row, true)
        assertEquals(listOf("feed:all:-", "confirm:e1"), repository.calls)
        assertEquals("scheduled", vm.items.single().event.status)
        assertEquals(0, vm.pendingCount)
        assertEquals(listOf("notifications.confirmedToast"), requests.banners)
        assertEquals(listOf(listOf<Any>("Aigul")), requests.bannerArgs)
    }

    @Test fun decliningSendsTheCancelCallAndShowsTheBannerWithoutArguments() {
        val row = notification("n1", requestEvent("e1"))
        repository.feedFor = { _, _ -> NotificationPage(listOf(row), null, 0, 3) }
        vm.load("all")
        vm.respond(row, false)
        assertEquals("decline:e1", repository.calls.last())
        assertEquals("cancelled", vm.items.single().event.status)
        assertEquals(2, vm.pendingCount)
        assertEquals(listOf("notifications.declinedToast"), requests.banners)
        assertEquals(listOf(emptyList<Any>()), requests.bannerArgs)
    }

    @Test fun thePendingCountNeverGoesBelowZeroAndARowThatWasNotPendingDoesNotChangeIt() {
        val done = notification("n1", requestEvent("e1", status = "scheduled"))
        val waiting = notification("n2", requestEvent("e2"))
        repository.feedFor = { _, _ -> NotificationPage(listOf(done, waiting), null, 0, 0) }
        vm.load("all")
        vm.respond(done, false)
        vm.respond(waiting, true)
        assertEquals(0, vm.pendingCount)
    }

    @Test fun aFailedDecisionIsReportedShowsNoBannerAndDoesNotRollBack() {
        val row = notification("n1", requestEvent("e1"))
        repository.feedFor = { _, _ -> NotificationPage(listOf(row), null, 0, 1) }
        vm.load("all")
        repository.fails = true
        vm.respond(row, true)
        assertEquals(1, requests.reported.size)
        assertTrue(requests.banners.isEmpty())
        assertEquals("scheduled", vm.items.single().event.status)
        assertEquals(0, vm.pendingCount)
    }

    @Test fun theOptimisticChangeIsAppliedEvenWhenTheSaveIsIgnoredBecauseAnotherRuns() {
        val row = notification("n1", requestEvent("e1"))
        repository.feedFor = { _, _ -> NotificationPage(listOf(row), null, 0, 1) }
        vm.load("all")
        requests.busy = true
        vm.respond(row, false)
        assertFalse(repository.calls.any { it.startsWith("decline") })
        assertEquals("cancelled", vm.items.single().event.status)
        assertEquals(0, vm.pendingCount)
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun homeConfirmAndDeclineDropTheRequestThenCallBack() {
        repository.pending = listOf(requestEvent("e1"), requestEvent("e2"))
        store.load()
        assertEquals(listOf("e1", "e2"), store.pending.map { it.id })
        val order = mutableListOf<String>()
        store.confirm("e1") { order.add("done:" + store.pending.map { it.id }) }
        store.decline("e2") { order.add("done:" + store.pending.map { it.id }) }
        assertEquals(listOf("pending", "confirm:e1", "decline:e2"), repository.calls)
        assertEquals(listOf("done:[e2]", "done:[]"), order)
        assertTrue(store.pending.isEmpty())
    }

    @Test fun anAnswerRequestedBeforeADropIsNotApplied() {
        repository.pending = listOf(requestEvent("e1"), requestEvent("e2"))
        store.load()
        val generation = store.beginRefresh()
        store.confirm("e1") {}
        store.apply(listOf(requestEvent("e1"), requestEvent("e2")), generation)
        assertEquals(listOf("e2"), store.pending.map { it.id })
    }

    @Test fun aFailedPendingLoadIsReportedAndKeepsTheList() {
        repository.pending = listOf(requestEvent("e1"))
        store.load()
        repository.fails = true
        store.load()
        assertEquals(1, requests.reported.size)
        assertEquals(listOf("e1"), store.pending.map { it.id })
    }

    @Test fun aStoreWithoutARepositoryDoesNothingOnLoadAndReportsADecision() {
        val bare = BookingRequestsStore(requests, null)
        assertNull(bare.load())
        assertNull(bare.loadFeed("all"))
        bare.confirm("e1") { fail("No callback without a repository") }
        assertEquals(1, requests.reported.size)
    }

    @Test fun resetClearsTheFeedTheCountsAndTheWaitingList() {
        repository.pending = listOf(requestEvent("e1"))
        repository.feedFor = { _, _ -> page("a", next = "a", unread = 3, pending = 2) }
        store.load()
        vm.load("all")
        store.reset()
        assertTrue(vm.items.isEmpty())
        assertNull(vm.cursor)
        assertEquals(0, vm.pendingCount)
        assertFalse(store.hasUnread)
        assertTrue(store.pending.isEmpty())
        assertFalse(vm.loaded)
    }
}
