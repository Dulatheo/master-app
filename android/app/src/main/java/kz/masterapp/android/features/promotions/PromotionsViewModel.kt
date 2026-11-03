package kz.masterapp.android.features.promotions

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*

/**
 * Promotions: the shared promotions by status, and every promotion save with its success banner.
 * Screen-local drafts, the collapsed "finished" section and the editor stay in the views.
 */
class PromotionsViewModel(private val store: PromotionsStore, private val requests: RequestCoordinator) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val isEmpty: Boolean get() = store.items.isEmpty()
    val today: String get() = store.today
    /** The promotions running today, for More's row. */
    val activeCount: Int get() = store.activeCount

    /** The promotions with this [status] ("active", "planned" or "finished"), oldest start first. */
    fun items(status: String): List<Promotion> = store.items.filter { it.status(store.today) == status }.sortedBy { it.startsOn }

    fun status(of: Promotion): String = of.status(store.today)

    fun load(): Job? = store.load()

    fun save(id: String?, input: PromotionInput, onSaved: () -> Unit) =
        store.save(id, input) { onSaved(); requests.showBanner("banner.promotionSaved") }

    fun stop(id: String, onDone: () -> Unit) =
        store.stop(id) { onDone(); requests.showBanner("banner.promotionStopped") }

    fun delete(id: String, onDone: () -> Unit) =
        store.delete(id) { onDone(); requests.showBanner("banner.promotionDeleted") }
}

@Composable fun promotionsViewModel(dependencies: AppDependencies): PromotionsViewModel =
    viewModel(factory = viewModelFactory { initializer { PromotionsViewModel(dependencies.promotions, dependencies.session) } })
