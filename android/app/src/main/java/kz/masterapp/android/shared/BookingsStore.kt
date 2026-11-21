package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.bookings.BookingsRepository
import kz.masterapp.core.*

/**
 * The bookings of the workspace, shared by Home, the Schedule, the client card, the appointment sheet
 * and the Notifications feed: the loaded rows, the month's completed-visit count, and the actions on
 * one booking. [repository] is null without an `Api`. [onNoteSaved] lets the history list show a new
 * note right away. The schedule store loads the days and passes the rows to [applyHome] and [applyDay].
 */
// Breaks stay in [events] with the bookings on purpose: the server's order of the two decides the
// conflict text, equal starts on Home and the lanes on the timeline. BreaksStore creates and queries them.
class BookingsStore(
    private val requests: RequestCoordinator,
    private val repository: BookingsRepository?,
    private val onNoteSaved: (String, String) -> Unit,
) {
    var events by mutableStateOf<List<Event>>(emptyList()); private set
    /** Completed visits in the current calendar month. */
    var monthDone by mutableIntStateOf(0); private set
    /** True after the first Home answer: only then are visits and history pages merged. */
    var loaded by mutableStateOf(false); private set

    private val connected: BookingsRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    /** Loads one client's visits; they replace that client's bookings in [events]. */
    fun loadClientVisits(id: String): Job? {
        val repo = repository ?: return null
        return requests.scope.launch {
            try { applyClientVisits(id, requests.read("client:$id") { repo.clientVisits(id) }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    // Saves

    fun cancel(id: String, onDone: () -> Unit = {}) = requests.write({ connected.cancel(id) }, onDone)

    fun confirm(id: String, onDone: () -> Unit = {}) = requests.write({ connected.confirm(id) }, onDone)

    /** The new status arrives with the reload. */
    fun setNoShow(id: String, noShow: Boolean, onDone: () -> Unit = {}) = requests.write({ connected.setNoShow(id, noShow) }, onDone)

    fun restore(id: String, onDone: () -> Unit = {}) = requests.write({ connected.restore(id) }, onDone)

    /** The new amount and the totals (history, client card, reports) arrive with the reload. */
    fun setAmount(id: String, amountMinor: Long?, onDone: () -> Unit = {}) = requests.write({ connected.setAmount(id, amountMinor) }, onDone)

    /** Saves the master's note on one visit; lists show it right away, without a reload. */
    fun saveNote(id: String, note: String, onSaved: () -> Unit = {}) = requests.save {
        val text = note.trim()
        connected.saveNote(id, text)
        events = events.map { if (it.id == id) it.copy(note = text) else it }
        onNoteSaved(id, text)
        onSaved()
    }

    // Updates from the session

    /** The Home answer replaces that day's scheduled bookings and breaks; its other rows stay. */
    fun applyHome(day: String, items: List<Event>) {
        val kept = events.filter { event -> dayOf(event.start).toString() != day || !replacesOnHome(event) }
        events = (items + kept).distinctBy { it.id }
        loaded = true
    }

    /** A day answer replaces everything on that day except cancelled and no-show rows. */
    fun applyDay(day: String, items: List<Event>) {
        if (!loaded) return
        val kept = events.filter { event -> dayOf(event.start).toString() != day || event.status == "cancelled" || event.status == "no_show" }
        events = (items + kept).distinctBy { it.id }
    }

    private fun applyClientVisits(id: String, items: List<Event>) {
        if (!loaded) return
        events = events.filter { it.clientId != id || it.kind != "booking" } + items
    }

    /** One visit read on its own (a tapped push about a visit that was not loaded) joins the list. */
    fun upsert(event: Event) {
        if (!loaded) return
        events = events.filter { it.id != event.id } + event
    }

    /** Merges a history page; false while the first Home answer is not in. */
    fun applyHistory(page: HistoryPage): Boolean {
        if (!loaded) return false
        events = events.filter { old -> page.items.none { it.id == old.id } } + page.items
        monthDone = page.monthDone
        return true
    }

    /** The count that comes with the booking page; it applies even before Home. */
    @JvmName("applyMonthDone")
    fun setMonthDone(count: Int) { monthDone = count }

    /** Sign-out: nothing of this master stays. */
    fun reset() {
        events = emptyList(); monthDone = 0; loaded = false
    }
}

private fun replacesOnHome(event: Event) = event.status == "scheduled" && (event.kind == "booking" || event.kind == "break")
