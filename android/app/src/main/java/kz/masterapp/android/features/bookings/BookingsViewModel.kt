package kz.masterapp.android.features.bookings

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.AppointmentStatus
import kz.masterapp.android.appointmentStatus
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*
import java.time.Instant

/**
 * The appointment sheet and the booking card's actions: finding the shown visit, the client's notes
 * around it, and cancel, confirm, no-show, restore and note save with the banner each one shows.
 * Each banner appears before the caller's callback runs, except the note, which closes the editor first.
 */
class BookingsViewModel(
    private val bookings: BookingsStore,
    private val history: HistoryStore,
    private val clients: ClientsStore,
    private val requests: RequestCoordinator,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    /** Completed visits in the current month, for More's history row. */
    val monthDone: Int get() = bookings.monthDone

    /** The visit with this id from the booking list, then from the history list. */
    fun event(id: String): Event? = bookings.events.firstOrNull { it.id == id } ?: history.items.firstOrNull { it.id == id }

    /** The client's latest earlier finished booking that has a note, shown as the "last time" note. */
    fun lastNotedVisit(event: Event): Event? =
        bookings.events.filter { it.kind == "booking" && it.clientId == event.clientId && it.id != event.id && instant(it.start) < instant(event.start) }
            .filter { it.appointmentStatus() == AppointmentStatus.DONE && it.note.isNotBlank() }.maxByOrNull { instant(it.start) }

    /** The permanent note about the client from the roster. */
    fun aboutClient(event: Event): String? =
        clients.items.firstOrNull { it.id == event.clientId }?.note?.trim()?.takeIf { it.isNotEmpty() }

    /** A future visit's "last time" note needs the client's earlier visits. */
    fun loadVisitsFor(event: Event) {
        if (instant(event.start) > Instant.now()) event.clientId?.let { bookings.loadClientVisits(it) }
    }

    fun cancel(event: Event, onDone: () -> Unit) =
        bookings.cancel(event.id) { requests.showBanner("banner.appointmentCancelled"); onDone() }

    /** The request leaves the waiting list through the reload; there is no banner. */
    fun confirm(event: Event) = bookings.confirm(event.id)

    fun markNoShow(event: Event, onDone: () -> Unit) =
        bookings.setNoShow(event.id, true) { requests.showBanner("banner.noShowMarked"); onDone() }

    /** A no-show goes back to completed. */
    fun restoreDone(event: Event, onDone: () -> Unit) =
        bookings.setNoShow(event.id, false) { requests.showBanner("banner.statusChanged"); onDone() }

    /** A cancelled booking that has not started comes back. */
    fun restore(event: Event, onDone: () -> Unit) =
        bookings.restore(event.id) { requests.showBanner("banner.appointmentRestored"); onDone() }

    /**
     * A completed visit's amount in minor units; null, or the calculated cost typed back, resets it so the
     * visit is not marked as changed. An unchanged amount just closes.
     */
    fun saveAmount(event: Event, amountMinor: Long?, onClose: () -> Unit) {
        val amount = amountMinor?.takeIf { it != event.calculatedCost }
        if (amount == event.finalMinor) return onClose()
        bookings.setAmount(event.id, amount) { onClose(); requests.showBanner("banner.amountSaved") }
    }

    /** [removed] is a note that was cleared; the banner says so. */
    fun saveNote(event: Event, text: String, removed: Boolean, onClose: () -> Unit) =
        bookings.saveNote(event.id, text) { onClose(); requests.showBanner(if (removed) "banner.noteDeleted" else "banner.noteSaved") }
}

@Composable fun bookingsViewModel(dependencies: AppDependencies): BookingsViewModel =
    viewModel(factory = viewModelFactory { initializer { BookingsViewModel(dependencies.bookings, dependencies.history, dependencies.clients, dependencies.session) } })
