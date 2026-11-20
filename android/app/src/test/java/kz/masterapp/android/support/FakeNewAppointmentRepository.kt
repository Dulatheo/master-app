package kz.masterapp.android.support

import kz.masterapp.android.features.newappointment.NewAppointmentRepository
import kz.masterapp.core.*

/** An in-memory new-appointment repository that records its calls and can fail. */
class FakeNewAppointmentRepository : NewAppointmentRepository {
    /** What the "server" answers for free slots. */
    var starts: List<String> = emptyList()
    var createdId: String? = "booking-1"
    var fails = false
    /** "availability:DAY:MINUTES:BUFFER" in call order. */
    val calls = mutableListOf<String>()
    /** The arguments of each booking created. */
    val created = mutableListOf<Created>()

    class Created(
        val client: Client, val services: List<Service>, val starts: List<String>, val note: String, val remindClient: Boolean,
        val expectedWorkplaces: List<Workplace?>?, val bufferMinutes: Int, val discount: VisitDiscount?,
    )

    override suspend fun availability(day: String, minutes: Int, buffer: Int): List<String> {
        calls.add("availability:$day:$minutes:$buffer")
        if (fails) throw ApiFailure(status = 500)
        return starts
    }

    override suspend fun createBooking(
        client: Client, services: List<Service>, starts: List<String>, note: String, remindClient: Boolean,
        expectedWorkplaces: List<Workplace?>?, bufferMinutes: Int, discount: VisitDiscount?, reminderLead: String?,
    ): String? {
        created.add(Created(client, services, starts, note, remindClient, expectedWorkplaces, bufferMinutes, discount))
        if (fails) throw ApiFailure(status = 500)
        return createdId
    }
}
