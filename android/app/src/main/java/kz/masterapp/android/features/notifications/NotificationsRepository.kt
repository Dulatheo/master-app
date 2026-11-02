package kz.masterapp.android.features.notifications

import kz.masterapp.core.*

/** Booking-request and notification data in feature terms. Callers wrap decisions in `RequestCoordinator`. */
interface NotificationsRepository {
    /** The booking requests still waiting for the master, for Home. */
    suspend fun pendingRequests(): List<Event>
    /** One page of the feed for [filter] ("all", "requests", "cancellations"), after [cursor] when set. */
    suspend fun feed(filter: String, cursor: String?): NotificationPage
    suspend fun confirm(id: String)
    /** Declines a request. */
    suspend fun decline(id: String)
}

class ApiNotificationsRepository(private val api: Api) : NotificationsRepository {
    override suspend fun pendingRequests(): List<Event> = api.bookingRequests()
    override suspend fun feed(filter: String, cursor: String?): NotificationPage = api.notifications(filter, cursor)
    override suspend fun confirm(id: String) { api.confirm(id) }
    override suspend fun decline(id: String) { api.cancel(id) }
}
