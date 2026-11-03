package kz.masterapp.android.features.newappointment

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppState
import kz.masterapp.android.shared.BookingDraft
import kz.masterapp.android.shared.BookingRequest
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.core.*

/**
 * The new appointment form: the draft, the promotions of the visit day, the free slots, adding a
 * service from the form, discarding, and the save with the banner that jumps to the new block.
 * [saveServices] saves the whole catalog; [onDone] leaves the form for the main screen. Both come
 * from the session. [profile] is the master's profile from the session.
 */
class NewAppointmentViewModel(
    private val newAppointment: NewAppointmentStore,
    private val schedule: ScheduleStore,
    private val promotions: PromotionsStore,
    private val clientsStore: ClientsStore,
    private val requests: RequestCoordinator,
    private val profileOf: () -> Profile?,
    private val saveServices: (List<Service>, () -> Unit) -> Unit,
    private val onDone: () -> Unit,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val profile: Profile? get() = profileOf()
    val draft: BookingDraft get() = newAppointment.draft
    val clients: List<Client> get() = clientsStore.items

    fun update(change: (BookingDraft) -> BookingDraft) = newAppointment.update(change)

    fun promotionsOn(day: String): List<Promotion> = promotions.on(day)

    /** The form opened: the promotions are read again. */
    fun appear() { promotions.load() }

    fun loadClients(): Job? = clientsStore.load()

    /** Shows a failed request in the shared error alert. */
    fun report(error: Throwable) = requests.report(error)

    /**
     * The free starts of a visit of [minutes]. The current start is dropped when the answer does not
     * contain it. A failure is thrown for the screen to show with Retry.
     */
    suspend fun loadSlots(day: String, minutes: Int, buffer: Int): List<String> {
        val slots = newAppointment.availability(day, minutes, buffer)
        val start = newAppointment.draft.start
        if (start != null && slots.none { instant(it) == instant(start) }) newAppointment.update { it.copy(start = null) }
        return slots
    }

    /** Saves the booking for [selected] with [discount] (the one that takes something off, or null). */
    fun create(selected: Client, discount: VisitDiscount?) {
        val draft = newAppointment.draft
        newAppointment.create({
            val minutes = draft.services.sumOf { it.minutes }
            BookingRequest(selected, draft.services, listOf(draft.start!!), draft.note, draft.remindClient,
                listOf(draft.start).map { start -> profileOf()?.workplaceAt(start, minutes) }, draft.bufferMinutes, discount)
        }) { id ->
            schedule.markForRefresh(draft.day)
            onDone()
            requests.showBanner("banner.appointmentAdded", null, false) {
                schedule.scheduleDay = draft.day
                id?.let { schedule.highlightTimeline(it) }
            }
            newAppointment.reset()
        }
    }

    /** Saves [created] into the catalog; [onAdded] runs when it was also added to the draft. */
    fun addService(created: Service, onAdded: () -> Unit) {
        saveServices(profileOf()?.services.orEmpty() + created) {
            if (newAppointment.draft.services.size < 20) {
                newAppointment.update { it.copy(services = it.services + created, start = null) }
                onAdded()
            }
        }
    }

    /** Throws the draft away and leaves the form. */
    fun discard() { newAppointment.reset(); onDone() }
}

// TODO(arch): module 8a - AppState still assembles the stores and is the request coordinator.
// TODO(arch): module 8b - saving the catalog and leaving the form are session and navigation calls.
@Composable fun newAppointmentViewModel(state: AppState): NewAppointmentViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            NewAppointmentViewModel(state.newAppointment, state.schedule, state.promotions, state.clients, state, { state.workspace?.master?.profile },
                { services, onSaved -> state.saveServices(services, onSaved) }, { state.route = "main" })
        }
    })
