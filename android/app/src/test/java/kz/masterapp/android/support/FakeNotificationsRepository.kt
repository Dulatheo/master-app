package kz.masterapp.android.support

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.features.notifications.NotificationsRepository
import kz.masterapp.core.*

/** An in-memory notifications repository that records its calls, can fail and can wait on a gate. */
class FakeNotificationsRepository : NotificationsRepository {
    var pending = emptyList<Event>()
    /** What the "server" answers for a feed call with this filter and cursor. */
    var feedFor: (String, String?) -> NotificationPage = { _, _ -> NotificationPage() }
    var fails = false
    /** When set, the next `feed` waits for it: a read still in flight. */
    var gate: CompletableDeferred<Unit>? = null
    val calls = mutableListOf<String>()
    /** Runs inside every call with its name, before the call answers; for example to sign out mid-request. */
    var onCall: (String) -> Unit = {}

    private fun enter(call: String) {
        calls.add(call)
        onCall(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun pendingRequests(): List<Event> {
        enter("pending")
        return pending
    }

    override suspend fun feed(filter: String, cursor: String?): NotificationPage {
        val waiting = gate
        gate = null
        enter("feed:$filter:${cursor ?: "-"}")
        waiting?.await()
        return feedFor(filter, cursor)
    }

    override suspend fun confirm(id: String) { enter("confirm:$id") }

    override suspend fun decline(id: String) { enter("decline:$id") }
}

fun requestEvent(id: String, status: String = "pending", client: String = "Client $id") = Event(
    id = id, kind = "booking", clientName = client, start = "2030-01-01T10:00:00Z", end = "2030-01-01T11:00:00Z", status = status,
)

fun notification(id: String, event: Event = requestEvent("e-$id"), kind: String = "booking_request", readAt: String? = null) =
    MasterNotification(id, kind, "2030-01-01T09:00:00Z", readAt, event)
