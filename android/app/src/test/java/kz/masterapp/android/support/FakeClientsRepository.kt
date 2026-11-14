package kz.masterapp.android.support

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.features.clients.ClientsRepository
import kz.masterapp.core.*

/** An in-memory clients repository that records its calls and can fail, wait or react mid-call. */
class FakeClientsRepository : ClientsRepository {
    var clients = emptyList<Client>()
    var groups: ClientGroupSettings? = null
    var counts: ClientGroupCounts? = null
    var savedGroups = ClientGroupSettings.Defaults
    var fails = false
    /** When set, `roster` waits for it: a read still in flight. */
    var rosterGate: CompletableDeferred<Unit>? = null
    /** Runs after the server "answered" a roster read and before the caller gets it. */
    var onRosterRead: () -> Unit = {}
    var onSaveGroups: () -> Unit = {}
    /** Runs after the server "answered" a card read and before the caller gets it. */
    var onCardRead: () -> Unit = {}
    val calls = mutableListOf<String>()
    val updates = mutableListOf<ClientUpdate>()
    val created = mutableListOf<Client>()
    val discounts = mutableListOf<ClientDiscount?>()
    val blocks = mutableListOf<Boolean>()

    private fun enter(call: String) {
        calls.add(call)
        if (fails) throw ApiFailure(status = 500)
    }

    override suspend fun roster(): ClientList {
        enter("roster")
        rosterGate?.await()
        val list = ClientList(clients, groups, counts)
        onRosterRead()
        return list
    }

    override suspend fun card(id: String): ClientCardPage {
        enter("card:$id")
        val row = clients.firstOrNull { it.id == id } ?: Client(id = id, name = "Card $id", phone = "+77000000009")
        val page = ClientCardPage(ClientListItem(row.id, row.name, row.phone, row.note, row.blocked, row.visitCount,
            lastVisitAt = row.lastVisitAt, firstVisitAt = row.firstVisitAt, group = row.group, discount = row.discount),
            ClientCardStats(0, 0L, 0L, null, null, null, null), null)
        onCardRead()
        return page
    }

    override suspend fun groups(preview: ClientGroupSettings?): ClientGroupsPage {
        enter("groups:${preview != null}")
        return ClientGroupsPage(savedGroups, ClientGroupSettings.Defaults, ClientGroupCounts(all = clients.size))
    }

    override suspend fun saveGroups(settings: ClientGroupSettings): ClientGroupSettings {
        enter("saveGroups")
        savedGroups = settings
        onSaveGroups()
        return settings
    }

    override suspend fun create(client: Client) { enter("create"); created.add(client) }
    override suspend fun update(id: String, update: ClientUpdate) { enter("update:$id"); updates.add(update) }
    override suspend fun setBlocked(id: String, blocked: Boolean) { enter("block:$id"); blocks.add(blocked) }
    override suspend fun delete(id: String) { enter("delete:$id"); clients = clients.filter { it.id != id } }
    override suspend fun setDiscount(id: String, discount: ClientDiscount?) { enter("discount:$id"); discounts.add(discount) }
}
