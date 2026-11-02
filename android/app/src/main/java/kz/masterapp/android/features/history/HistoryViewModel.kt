package kz.masterapp.android.features.history

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppState
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*

/**
 * History: the loaded visits grouped by day, the stats, and paging. Period, filter and the open
 * visit stay in the view.
 */
class HistoryViewModel(private val store: HistoryStore, private val requests: RequestCoordinator) : ViewModel() {
    val items: List<Event> get() = store.items
    val stats: HistoryStats get() = store.stats
    val loading: Boolean get() = store.loading
    /** Null on the last page; the screen re-checks paging when it changes. */
    val cursor: String? get() = store.cursor
    val days: Map<java.time.LocalDate, List<Event>> get() = store.items.groupBy { dayOf(it.start) }
    val showsEmpty: Boolean get() = store.items.isEmpty() && !store.loading
    /** Pull-to-refresh shows only over rows already on screen. */
    val refreshing: Boolean get() = store.loading && store.items.isNotEmpty()

    fun load(period: HistoryPeriod, filter: HistoryFilter): Job? = store.load(period, filter)

    fun refresh(): Job? = store.load()

    /** Loads the next page once the last visible row is within nine of the end. */
    fun loadMoreIfNeeded(lastVisibleId: String?) {
        val index = store.items.indexOfFirst { it.id == lastVisibleId }
        if (index >= 0 && index >= store.items.size - 9) store.load(more = true)
    }

    fun event(id: String?): Event? = store.items.firstOrNull { it.id == id }
}

// TODO(arch): module 8a - AppState still assembles the store and is the request coordinator.
@Composable fun historyViewModel(state: AppState): HistoryViewModel =
    viewModel(factory = viewModelFactory { initializer { HistoryViewModel(state.history, state) } })
