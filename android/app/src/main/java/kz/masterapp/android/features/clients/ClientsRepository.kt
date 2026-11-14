package kz.masterapp.android.features.clients

import kz.masterapp.core.*

/** Client data in feature terms. Callers wrap saves in `RequestCoordinator.save` or `write`. */
interface ClientsRepository {
    /** The roster with the group thresholds and chip counts that came with it. */
    suspend fun roster(): ClientList
    /** The client card: contact, group, totals and the next visit. */
    suspend fun card(id: String): ClientCardPage
    /** Thresholds plus counts; a [preview] counts without saving. */
    suspend fun groups(preview: ClientGroupSettings?): ClientGroupsPage
    suspend fun saveGroups(settings: ClientGroupSettings): ClientGroupSettings
    suspend fun create(client: Client)
    suspend fun update(id: String, update: ClientUpdate)
    suspend fun setBlocked(id: String, blocked: Boolean)
    /** Deletes the client with their visit history; the server refuses while a visit is upcoming. */
    suspend fun delete(id: String)
    /** Sets or removes (null) the personal discount; existing bookings keep theirs. */
    suspend fun setDiscount(id: String, discount: ClientDiscount?)
}

class ApiClientsRepository(private val api: Api) : ClientsRepository {
    override suspend fun roster(): ClientList = api.clientList()
    override suspend fun card(id: String): ClientCardPage = api.clientCard(id)
    override suspend fun groups(preview: ClientGroupSettings?): ClientGroupsPage = api.clientGroups(preview)
    override suspend fun saveGroups(settings: ClientGroupSettings): ClientGroupSettings = api.saveClientGroups(settings).settings
    override suspend fun create(client: Client) { api.createClient(client) }
    override suspend fun update(id: String, update: ClientUpdate) { api.updateClient(id, update) }
    override suspend fun setBlocked(id: String, blocked: Boolean) { api.blockClient(id, blocked) }
    override suspend fun delete(id: String) { api.deleteClient(id) }
    override suspend fun setDiscount(id: String, discount: ClientDiscount?) { api.clientDiscount(id, discount) }
}
