package kz.masterapp.android.features.notifications

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.BookingRequestsStore
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.core.*

/**
 * Notifications: the feed, its counts and the decision on a request row. The feed and the counts live
 * in [BookingRequestsStore] because a sign-out clears them and the tab bar reads the unread dot. The
 * filter stays in the screen. The banner after a decision is shown here.
 */
class NotificationsViewModel(
    private val store: BookingRequestsStore,
    private val settings: BookingSettingsStore,
    private val bookingsStore: BookingsStore,
    private val schedule: ScheduleStore,
    private val requests: RequestCoordinator,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val items: List<MasterNotification> get() = store.items
    val cursor: String? get() = store.cursor
    val loading: Boolean get() = store.loading
    val loaded: Boolean get() = store.loaded
    val pendingCount: Int get() = store.pendingCount
    /** With auto-confirm on there is nothing to decide: rows show no buttons and the Requests chip is "Bookings". */
    val autoConfirm: Boolean get() = settings.page?.autoConfirm == true
    /** The screen reloads the feed when the booking list changes. */
    val bookings: List<Event> get() = bookingsStore.events
    /** The screen reloads the feed when the closed days change; they used to be part of the workspace. */
    val closedDays: List<String> get() = schedule.closedDays
    /** The screen reloads the feed when the booking page or the custom services change. */
    val bookingPage: BookingPage? get() = settings.page
    val customServices: List<CustomService> get() = settings.customServices

    /** Home's waiting requests, by start. */
    val pending: List<Event> get() = store.pending.sortedBy { it.start }
    /** The tab bar's unread dot. */
    val hasUnread: Boolean get() = store.hasUnread

    /** Home opened or was pulled down: the waiting list is read again. */
    fun loadPending() { store.load() }

    /** Home's confirm: the request leaves the list, then [onDone], then the banner. */
    fun confirmPending(event: Event, onDone: () -> Unit = {}) =
        store.confirm(event.id) { onDone(); requests.showBanner("banner.requestConfirmed") }

    /** Home's decline, the same way. */
    fun declinePending(event: Event, onDone: () -> Unit = {}) =
        store.decline(event.id) { onDone(); requests.showBanner("banner.requestDeclined") }

    /** The page decides [autoConfirm]; read it when the screen opens. */
    fun appear() { settings.loadPage() }

    fun load(filter: String) { store.loadFeed(filter, reset = true) }

    fun loadMore(filter: String) { store.loadFeed(filter, reset = false) }

    fun respond(item: MasterNotification, confirm: Boolean) =
        store.respond(item.id, item.event.id, confirm) {
            requests.showBanner(
                if (confirm) "notifications.confirmedToast" else "notifications.declinedToast",
                if (confirm) listOf(item.event.clientName) else emptyList(),
            )
        }
}

@Composable fun notificationsViewModel(dependencies: AppDependencies): NotificationsViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            NotificationsViewModel(dependencies.bookingRequests, dependencies.bookingSettings, dependencies.bookings, dependencies.schedule, dependencies.session)
        }
    })
