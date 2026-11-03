package kz.masterapp.android.shared

import kz.masterapp.android.features.schedule.ScheduleRepository
import kz.masterapp.core.*

/**
 * Breaks the master adds on the timeline. The rows stay in [BookingsStore.events] with the bookings,
 * because the server's interleaving of the two decides the conflict text and equal-start order; this
 * store creates a break and answers the break queries. [repository] is null without an `Api`.
 */
class BreaksStore(
    private val requests: RequestCoordinator,
    private val repository: ScheduleRepository?,
    private val bookings: BookingsStore,
) {
    private val connected: ScheduleRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    /** The breaks that start on [day], in stored order. */
    fun on(day: String): List<Event> = bookings.events.filter { it.kind == "break" && dayOf(it.start).toString() == day }

    /** Saves a break; [onCreated] gets its id once the save is in, before the reload. */
    fun create(start: String, minutes: Int, onCreated: (String?) -> Unit) {
        var id: String? = null
        requests.write({ id = connected.createBreak(start, minutes) }, { onCreated(id) })
    }
}
