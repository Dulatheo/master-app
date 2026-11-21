package kz.masterapp.android.features.bookings

import kz.masterapp.core.*

/** The master's bookings in feature terms. Booking creation stays with the schedule. */
interface BookingsRepository {
    /** Every visit of one client. */
    suspend fun clientVisits(id: String): List<Event>
    suspend fun cancel(id: String)
    suspend fun confirm(id: String)
    /** Brings back a cancelled booking that has not started. */
    suspend fun restore(id: String)
    /** Marks a finished visit as a no-show, or returns it to completed. */
    suspend fun setNoShow(id: String, noShow: Boolean)
    suspend fun saveNote(id: String, note: String)
    /** What a completed visit came to, in minor units; null goes back to services minus the discount. */
    suspend fun setAmount(id: String, amountMinor: Long?)
}

class ApiBookingsRepository(private val api: Api) : BookingsRepository {
    override suspend fun clientVisits(id: String): List<Event> = api.clientVisits(id)
    override suspend fun cancel(id: String) { api.cancel(id) }
    override suspend fun confirm(id: String) { api.confirm(id) }
    override suspend fun restore(id: String) { api.restore(id) }
    override suspend fun setNoShow(id: String, noShow: Boolean) { api.attendance(id, noShow) }
    override suspend fun saveNote(id: String, note: String) { api.bookingNote(id, note) }
    override suspend fun setAmount(id: String, amountMinor: Long?) { api.bookingAmount(id, amountMinor) }
}
