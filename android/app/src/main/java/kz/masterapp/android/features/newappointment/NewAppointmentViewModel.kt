package kz.masterapp.android.features.newappointment

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.listChangeKey
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.BookingDraft
import kz.masterapp.android.shared.BookingRequest
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.core.*

/**
 * The new appointment form: the draft, the promotions of the visit day, the free slots, adding a
 * service from the form, discarding, and the save with the banner that jumps to the new block.
 * [profileStore] saves the whole catalog; [router] leaves the form for the main screen.
 * [profileOf] is the master's profile from the session.
 */
class NewAppointmentViewModel(
    private val newAppointment: NewAppointmentStore,
    private val schedule: ScheduleStore,
    private val promotions: PromotionsStore,
    private val clientsStore: ClientsStore,
    private val requests: RequestCoordinator,
    private val profileOf: () -> Profile?,
    private val profileStore: ProfileStore,
    private val router: AppRouter,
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

    /** Saves the booking for [selected] with [discount] (the one that takes something off, or null); [remindClient] off without Premium. */
    /** [reminderLead]: the reminder time the form shows (the picked one, else the master's default). */
    fun create(selected: Client, discount: VisitDiscount?, remindClient: Boolean = newAppointment.draft.remindClient, reminderLead: String? = newAppointment.draft.reminderLead) {
        val draft = newAppointment.draft
        newAppointment.create({
            val minutes = draft.services.sumOf { it.minutes }
            BookingRequest(selected, draft.services, listOf(draft.start!!), draft.note, remindClient,
                listOf(draft.start).map { start -> profileOf()?.workplaceAt(start, minutes) }, draft.bufferMinutes, discount,
                reminderLead.takeIf { remindClient })
        }) { id ->
            schedule.markForRefresh(draft.day)
            router.closeToMain()
            requests.showBanner("banner.appointmentAdded", null, false) {
                schedule.scheduleDay = draft.day
                id?.let { schedule.highlightTimeline(it) }
            }
            newAppointment.reset()
        }
    }

    /** Saves [created] into the catalog; [onAdded] runs when it was also added to the draft. */
    fun addService(created: Service, onAdded: () -> Unit) {
        val services = profileOf()?.services.orEmpty() + created
        profileStore.saveServices(services) { before ->
            requests.showBanner(listChangeKey(before, services, { it.id }, "service"))
            if (newAppointment.draft.services.size < 20) {
                newAppointment.update { it.copy(services = it.services + created, start = null) }
                onAdded()
            }
        }
    }

    /** Throws the draft away and leaves the form. */
    fun discard() { newAppointment.reset(); router.closeToMain() }
}

@Composable fun newAppointmentViewModel(dependencies: AppDependencies): NewAppointmentViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            NewAppointmentViewModel(dependencies.newAppointment, dependencies.schedule, dependencies.promotions, dependencies.clients, dependencies.session,
                dependencies.profile, dependencies.profileStore, dependencies.router)
        }
    })
