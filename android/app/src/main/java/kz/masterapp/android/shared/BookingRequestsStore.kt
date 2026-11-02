package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.notifications.NotificationsRepository
import kz.masterapp.core.*

/**
 * The master's incoming booking requests, shared by Home (the waiting list and its confirm and
 * decline), the Notifications screen (the feed, its counts and the decisions on its rows), the tab
 * bar (the unread dot) and the save reload. [repository] is null without an `Api`.
 */
class BookingRequestsStore(
    private val requests: RequestCoordinator,
    private val repository: NotificationsRepository?,
) {
    /** Pending bookings for Home, loaded by their own request. */
    var pending by mutableStateOf<List<Event>>(emptyList()); private set
    /** The Notifications feed for the loaded filter. */
    var items by mutableStateOf<List<MasterNotification>>(emptyList()); private set
    var cursor by mutableStateOf<String?>(null); private set
    var loading by mutableStateOf(false); private set
    var loaded by mutableStateOf(false); private set
    var unreadCount by mutableIntStateOf(0); private set
    /** Booking requests still waiting for the master. Shown on the Requests filter; counted by the server per feed page. */
    var pendingCount by mutableIntStateOf(0); private set
    val hasUnread: Boolean get() = unreadCount > 0

    private var job: Job? = null
    /** Bumped by every drop; an answer that was requested before it must not bring the dropped item back. */
    private var generation = 0
    private var feedGeneration = 0
    private var loadedFilter: String? = null

    private val connected: NotificationsRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Pending requests

    /** Replaces Home's waiting list. A load already in flight is joined, not restarted. */
    fun load(): Job? {
        val repo = repository ?: return null
        job?.takeIf { it.isActive }?.let { return it }
        val captured = generation
        return requests.scope.launch {
            try {
                val list = requests.read("booking-requests") { repo.pendingRequests() }
                if (captured == generation) pending = list
            } catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }.also { job = it }
    }

    /** Captures the current generation for a reload that is about to read [requestsDuringSave]. */
    fun beginRefresh(): Int = generation

    /** The waiting list read by a save that is running, straight from the server. */
    suspend fun requestsDuringSave(): List<Event> = connected.pendingRequests()

    /** Applies the list read for [captured]; dropped if a request was removed meanwhile. */
    fun apply(list: List<Event>, captured: Int) {
        if (captured == generation) pending = list
    }

    // Feed

    /**
     * Replaces the feed, or with [reset] false appends the next page. Not a coordinator read: it does not
     * wait for a save and has no session check. A newer call wins if the filter changes mid-flight; an error
     * is reported even then.
     */
    fun loadFeed(filter: String, reset: Boolean = true): Job? {
        val repo = repository ?: return null
        if (!reset && (loading || cursor == null)) return null
        val after = if (reset) null else cursor
        val current = ++feedGeneration
        if (reset && loadedFilter != filter) {
            items = emptyList()
            cursor = null
            loaded = false
        }
        loading = true
        return requests.scope.launch {
            try {
                val page = repo.feed(filter, after)
                if (current != feedGeneration) return@launch
                items = if (reset) page.items else (items + page.items).distinctBy { it.id }
                cursor = page.nextCursor
                unreadCount = page.unreadCount
                pendingCount = page.pendingCount
                loadedFilter = filter
                loaded = true
            } catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
            finally { if (current == feedGeneration) loading = false }
        }
    }

    // Decisions

    /**
     * Confirms or declines the request behind a feed row. The row changes before the request is sent and
     * is not rolled back if it fails (or is ignored because another save runs). Home's list is not touched:
     * it follows the reload that comes after the save.
     */
    fun respond(notificationId: String, eventId: String, confirm: Boolean, onDone: () -> Unit) {
        val wasPending = items.any { it.id == notificationId && it.event.status == "pending" }
        if (wasPending && pendingCount > 0) pendingCount -= 1
        items = items.map {
            if (it.id == notificationId) it.copy(event = it.event.copy(status = if (confirm) "scheduled" else "cancelled")) else it
        }
        requests.write({ if (confirm) connected.confirm(eventId) else connected.decline(eventId) }, onDone)
    }

    /** Home's confirm: the request leaves the waiting list, then [onDone] runs, then the reload. */
    fun confirm(id: String, onDone: () -> Unit) =
        requests.write({ connected.confirm(id) }) { drop(id); onDone() }

    /** Home's decline, the same way. */
    fun decline(id: String, onDone: () -> Unit) =
        requests.write({ connected.decline(id) }) { drop(id); onDone() }

    private fun drop(id: String) {
        generation++
        pending = pending.filter { it.id != id }
    }

    // Updates from the session

    /**
     * A successful sign-out: the feed, the counts and the waiting list go and a feed answer in flight is
     * dropped. [loading] stays as it is, so a feed load in flight leaves it true until the next load, and
     * the waiting list's generation and job are left alone. A 401 sign-out does not call this.
     */
    fun reset() {
        items = emptyList(); cursor = null; unreadCount = 0; pendingCount = 0; pending = emptyList()
        loaded = false; loadedFilter = null; feedGeneration++
    }
}
