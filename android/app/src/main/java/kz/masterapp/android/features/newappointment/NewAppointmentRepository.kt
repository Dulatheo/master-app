package kz.masterapp.android.features.newappointment

import kz.masterapp.core.*

/** Free slots and booking creation, in feature terms. */
interface NewAppointmentRepository {
    /** The free start times of a visit of [minutes] on [day], with [buffer] minutes kept free after it. */
    suspend fun availability(day: String, minutes: Int, buffer: Int): List<String>
    /** Creates the booking and returns the id of the first created visit. */
    suspend fun createBooking(
        client: Client, services: List<Service>, starts: List<String>, note: String, remindClient: Boolean,
        expectedWorkplaces: List<Workplace?>?, bufferMinutes: Int, discount: VisitDiscount?, reminderLead: String?,
    ): String?
}

class ApiNewAppointmentRepository(private val api: Api) : NewAppointmentRepository {
    override suspend fun availability(day: String, minutes: Int, buffer: Int): List<String> = api.availability(day, minutes, buffer)
    override suspend fun createBooking(
        client: Client, services: List<Service>, starts: List<String>, note: String, remindClient: Boolean,
        expectedWorkplaces: List<Workplace?>?, bufferMinutes: Int, discount: VisitDiscount?, reminderLead: String?,
    ): String? = api.createBooking(client, services, starts, note, remindClient, expectedWorkplaces, bufferMinutes, discount, reminderLead).ids.firstOrNull()
}
