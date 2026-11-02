package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.history.HistoryRepository
import kz.masterapp.core.*

/**
 * The master's appointment history, shared by the History screen, the save reload and the
 * appointment sheet: the loaded pages, the cursor, the stats and the selected period and filter.
 * [repository] is null without an `Api`. [bookings] merges a page into the workspace and returns
 * whether it could.
 */
// TODO(arch): module 6 - [bookings] reaches back into AppState until the bookings store owns the workspace events.
class HistoryStore(
    private val requests: RequestCoordinator,
    private val repository: HistoryRepository?,
    private val bookings: (HistoryPage) -> Boolean,
) {
    var items by mutableStateOf<List<Event>>(emptyList()); private set
    var cursor by mutableStateOf<String?>(null); private set
    var stats by mutableStateOf(HistoryStats()); private set
    var loading by mutableStateOf(false); private set
    /** True once a page reached the workspace; only then does a save re-read the first page. */
    var loaded by mutableStateOf(false); private set
    private var period = HistoryPeriod.MONTH
    private var filter = HistoryFilter.ALL
    private var generation = 0

    private val connected: HistoryRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    /** Loads the first page of [period] and [filter], or with [more] the next one after the cursor. */
    fun load(period: HistoryPeriod = this.period, filter: HistoryFilter = this.filter, more: Boolean = false): Job? {
        val repo = repository ?: return null
        if (more && (loading || cursor == null)) return null
        val after = if (more) cursor else null
        val current = ++generation
        if (period != this.period || filter != this.filter) { items = emptyList(); cursor = null }
        this.period = period; this.filter = filter; loading = true
        return requests.scope.launch {
            try {
                val page = requests.read("history") { repo.page(period, filter, after) }
                if (current == generation) apply(page, more)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
            finally { if (current == generation) loading = false }
        }
    }

    /** A save re-reads the first page itself: the answer takes over any load in flight. */
    fun beginRefresh() { generation++; loading = false }

    /** The first page for the current period and filter, read by a save that is running. */
    suspend fun firstPageDuringSave(): HistoryPage = connected.page(period, filter, null)

    fun apply(page: HistoryPage, more: Boolean = false) {
        items = if (more) (items + page.items).distinctBy { it.id } else page.items
        cursor = page.nextCursor
        stats = page.stats
        loaded = bookings(page)
    }

    // Saves

    /** The master's note on one visit, shown in the list without a reload. */
    fun noteSaved(id: String, text: String) {
        items = items.map { if (it.id == id) it.copy(note = text) else it }
    }

    /** Sign-out: the pages go and any answer in flight is dropped; period and filter stay. */
    fun reset() {
        generation++
        items = emptyList(); cursor = null; stats = HistoryStats(); loading = false; loaded = false
    }
}
