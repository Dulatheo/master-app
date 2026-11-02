package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.promotions.PromotionsRepository
import kz.masterapp.core.*

/**
 * The master's promotions, shared by the Promotions screen, the More count and booking: the list,
 * the server's "today" they are judged against, and every promotion save. [repository] is null
 * without an `Api`.
 */
class PromotionsStore(private val requests: RequestCoordinator, private val repository: PromotionsRepository?) {
    var items by mutableStateOf<List<Promotion>>(emptyList()); private set
    /** The master's today ("YYYY-MM-DD"); the device date until the first answer. */
    var today by mutableStateOf(today().toString()); private set

    val activeCount: Int get() = items.count { it.status(today) == "active" }

    private val connected: PromotionsRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    /** Promotions a visit on [day] can use, oldest first (the server's tie order). */
    fun on(day: String) = items.filter { it.covers(day) }.sortedWith(compareBy({ it.startsOn }, { it.id }))

    // Reads

    fun load(): Job? {
        val repo = repository ?: return null
        return requests.scope.launch {
            try {
                val page = requests.read("promotions") { repo.list() }
                items = page.items
                today = page.today
            }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    // Saves

    /** Creates ([id] null) or edits a promotion; existing bookings keep their discount. */
    fun save(id: String?, input: PromotionInput, onSaved: () -> Unit) = requests.save {
        val saved = connected.save(id, input)
        items = items.filterNot { it.id == saved.id } + saved
        onSaved()
    }

    fun stop(id: String, onDone: () -> Unit) = requests.save {
        val saved = connected.stop(id)
        items = items.map { if (it.id == id) saved else it }
        onDone()
    }

    fun delete(id: String, onDone: () -> Unit) = requests.save {
        connected.delete(id)
        items = items.filterNot { it.id == id }
        onDone()
    }

    /** Sign-out: the list goes, the day stays. */
    fun reset() {
        items = emptyList()
    }
}
