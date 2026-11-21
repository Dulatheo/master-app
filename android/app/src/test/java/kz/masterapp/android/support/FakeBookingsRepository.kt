package kz.masterapp.android.support

import kz.masterapp.android.features.bookings.BookingsRepository
import kz.masterapp.core.*

/** An in-memory bookings repository that records its calls and can fail. */
class FakeBookingsRepository : BookingsRepository {
    /** What the "server" answers for each client's visits. */
    var visits: Map<String, List<Event>> = emptyMap()
    var fails = false
    /** "visits:id", "cancel:id", "confirm:id", "restore:id", "noShow:id:true", "note:id:text", "amount:id:minor" in call order. */
    val calls = mutableListOf<String>()

    private fun record(call: String) {
        calls.add(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun clientVisits(id: String): List<Event> { record("visits:$id"); return visits[id].orEmpty() }
    override suspend fun cancel(id: String) = record("cancel:$id")
    override suspend fun confirm(id: String) = record("confirm:$id")
    override suspend fun restore(id: String) = record("restore:$id")
    override suspend fun setNoShow(id: String, noShow: Boolean) = record("noShow:$id:$noShow")
    override suspend fun saveNote(id: String, note: String) = record("note:$id:$note")
    override suspend fun setAmount(id: String, amountMinor: Long?) = record("amount:$id:$amountMinor")
}
