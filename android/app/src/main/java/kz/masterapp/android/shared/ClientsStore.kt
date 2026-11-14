package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.features.clients.ClientsRepository
import kz.masterapp.core.*

/**
 * The master's clients, shared by the Clients tab, the client picker and booking: the roster with
 * its groups, the open client card, and every client save. [repository] is null without an `Api`.
 */
class ClientsStore(private val requests: RequestCoordinator, private val repository: ClientsRepository?) {
    var items by mutableStateOf<List<Client>>(emptyList()); private set
    /** The master's group thresholds and the chip counts that came with the roster. */
    var groups by mutableStateOf(ClientGroupSettings.Defaults); private set
    var counts by mutableStateOf<ClientGroupCounts?>(null); private set
    /** The open client card's totals; null until it arrives. */
    var card by mutableStateOf<ClientCardPage?>(null); private set
    /** True only until the first roster arrives. A later refresh keeps the rows. */
    var loading by mutableStateOf(false); private set
    var loaded by mutableStateOf(false); private set
    private var generation = 0
    /** Bumped by every sign-out; a save that started before it must not apply its answer. */
    private var resetCount = 0

    private val connected: ClientsRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    fun load(): Job? {
        val repo = repository ?: return null
        val current = ++generation
        if (!loaded) loading = true
        return requests.scope.launch {
            try { apply(requests.read("clients") { repo.roster() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
            finally { if (current == generation) loading = false }
        }
    }

    fun loadCard(id: String): Job? {
        val repo = repository ?: return null
        if (card?.client?.id != id) card = null
        return requests.scope.launch {
            try { applyCard(requests.read("card:$id") { repo.card(id) }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { requests.report(e) }
        }
    }

    /** Thresholds and counts; a [preview] counts with unsaved values and does not change the saved ones. */
    suspend fun groupsPage(preview: ClientGroupSettings? = null): ClientGroupsPage {
        val repo = connected
        val page = requests.read("client-groups" + (preview?.hashCode() ?: "")) { repo.groups(preview) }
        if (preview == null) groups = page.settings
        return page
    }

    /** The roster read by a save that is running, straight from the server. */
    suspend fun rosterDuringSave(): ClientList = connected.roster()

    // Saves

    fun create(client: Client, onSaved: () -> Unit) = requests.write({ connected.create(client) }, onSaved)

    /** Saves a client's name, phone and note, then re-reads the card. */
    fun update(id: String, update: ClientUpdate, onSaved: () -> Unit) = requests.write({
        val repo = connected
        val epoch = resetCount
        repo.update(id, update)
        val page = repo.card(id)
        if (epoch != resetCount) throw CancellationException()
        applyCard(page)
    }, onSaved)

    fun setBlocked(id: String, blocked: Boolean, onSaved: () -> Unit) = requests.write({ connected.setBlocked(id, blocked) }, onSaved)

    /** Deletes the client; the row leaves the roster once the server confirms it. */
    fun delete(id: String, onSaved: () -> Unit) = requests.write({
        val epoch = resetCount
        connected.delete(id)
        if (epoch != resetCount) throw CancellationException()
        items = items.filter { it.id != id }
        if (card?.client?.id == id) card = null
    }, onSaved)

    /** Sets or removes ([discount] null) the personal discount; existing bookings keep theirs. */
    fun setDiscount(id: String, discount: ClientDiscount?, onSaved: () -> Unit) = requests.write({
        val repo = connected
        val epoch = resetCount
        repo.setDiscount(id, discount)
        val page = repo.card(id)
        if (epoch != resetCount) throw CancellationException()
        applyCard(page)
    }, onSaved)

    /** Saves the thresholds; the roster is re-read so its groups follow. */
    fun saveGroups(settings: ClientGroupSettings, onSaved: () -> Unit) = requests.save {
        // These requests skip the read rules, so a sign-out during them is checked here.
        val repo = connected
        val epoch = resetCount
        val saved = repo.saveGroups(settings)
        if (epoch != resetCount) throw CancellationException()
        groups = saved
        if (loaded) {
            val list = repo.roster()
            if (epoch != resetCount) throw CancellationException()
            apply(list)
        }
        onSaved()
    }

    // Updates from the session

    fun apply(list: ClientList) {
        items = list.items
        list.groups?.let { groups = it }
        counts = list.counts
        loaded = true
    }

    /** Sign-out: nothing of this master stays, and answers still in flight are dropped. */
    fun reset() {
        resetCount++
        generation++
        items = emptyList()
        groups = ClientGroupSettings.Defaults
        counts = null
        loaded = false
        loading = false
    }

    private fun applyCard(page: ClientCardPage) {
        card = page
        val updated = page.client.asClient()
        items = items.map { if (it.id == updated.id) updated else it }
    }
}
