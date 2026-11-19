package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kz.masterapp.android.features.newappointment.NewAppointmentRepository
import kz.masterapp.core.*

data class BookingDraft(
    val client: Client? = null, val newClient: Client = Client(), val isNew: Boolean = false,
    val services: List<Service> = emptyList(), val day: String = today().toString(), val start: String? = null,
    val note: String = "", val remindClient: Boolean = false,
    /** The reminder time picked for this visit; null: the master's default. */
    val reminderLead: String? = null,
    /** "Перерыв после услуги": minutes kept free after the visit. */
    val bufferMinutes: Int = 0,
    /** The master's choice for this visit; until made, the client's own discount applies. */
    val discountChoice: VisitDiscount? = null, val discountTouched: Boolean = false,
) {
    /** Until the master picks one, the best of the client's discount and the promotions on the visit day. */
    fun discountFor(client: Client?, promotions: List<Promotion>, locked: Boolean = false): VisitDiscount? {
        // A promotion the master picked stops being valid when the day leaves its period: back to the best one.
        val stale = discountChoice?.promotion?.let { picked -> promotions.none { it.id == picked.id } } == true
        // Without Premium only a one-off discount applies: a client's own one or a promotion picked before is dropped.
        val premiumChoice = discountChoice != null && discountChoice?.source != "custom"
        if (discountTouched && !stale && !(locked && premiumChoice)) return discountChoice
        return if (locked) null else VisitDiscount.best(client?.discount, promotions, services.sumOf { it.priceMinor })
    }
}

/** What a booking save sends. */
class BookingRequest(
    val client: Client, val services: List<Service>, val starts: List<String>, val note: String, val remindClient: Boolean,
    val expectedWorkplaces: List<Workplace?>?, val bufferMinutes: Int = 0, val discount: VisitDiscount? = null,
    val reminderLead: String? = null,
)

/**
 * The booking the master is composing and the creation of a booking, for the form and for the
 * timeline's quick-create sheet. [repository] is null without an `Api`. [profile] is the master's
 * profile from the session.
 */
class NewAppointmentStore(
    private val requests: RequestCoordinator,
    private val repository: NewAppointmentRepository?,
    private val profile: () -> Profile?,
) {
    var draft by mutableStateOf(BookingDraft()); private set

    private val connected: NewAppointmentRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    fun update(change: (BookingDraft) -> BookingDraft) { draft = change(draft) }

    /** Starts a new draft; every other field is the default. */
    fun open(client: Client?, day: String, start: String?, services: List<Service>) {
        draft = BookingDraft(client = client, day = day, start = start, services = services)
    }

    fun reset() { draft = BookingDraft() }

    /** A past visit's services at the current catalog's duration and price; services no longer offered keep their own. */
    fun repeatServices(event: Event): List<Service> {
        val catalog = profile()?.services.orEmpty()
        return event.services.map { old -> catalog.firstOrNull { it.id == old.id } ?: catalog.firstOrNull { it.name == old.name } ?: old }
    }

    /** The free slots. This is not a coordinator read: it does not wait for a save and nothing drops its answer. */
    suspend fun availability(day: String, minutes: Int, buffer: Int): List<String> =
        (repository ?: throw ApiFailure(key = "backend.requestFailed")).availability(day, minutes, buffer)

    /**
     * Saves a booking; [request] is built when the save starts. [onCreated] gets the id of the first
     * created visit after the save, before the reload.
     */
    fun create(request: () -> BookingRequest, onCreated: (String?) -> Unit) {
        var id: String? = null
        requests.write({
            val r = request()
            id = connected.createBooking(r.client, r.services, r.starts, r.note, r.remindClient, r.expectedWorkplaces, r.bufferMinutes, r.discount, r.reminderLead)
        }, { onCreated(id) })
    }
}
