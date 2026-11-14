package kz.masterapp.android.features.clients

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*

/**
 * The Clients tab, the client card and "Группы клиентов": filters and search over the shared roster,
 * and every client save with its success banner. Screen-local drafts stay in the views.
 */
class ClientsViewModel(
    private val store: ClientsStore,
    private val bookings: BookingsStore,
    private val newAppointment: NewAppointmentStore,
    private val requests: RequestCoordinator,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val clients: List<Client> get() = store.items
    val loading: Boolean get() = store.loading
    val loaded: Boolean get() = store.loaded
    val groups: ClientGroupSettings get() = store.groups
    val counts: ClientGroupCounts? get() = store.counts

    fun client(id: String?): Client? = store.items.find { it.id == id }

    /** The open card, only if it is [id]'s. */
    fun card(id: String): ClientCardPage? = store.card?.takeIf { it.client.id == id }

    /** The chips: everyone not blocked, one group, or the blocked clients. */
    fun visibleClients(filter: String, search: String): List<Client> {
        val query = search.trim()
        val digits = query.filter(Char::isDigit)
        return store.items.filter { client ->
            val inFilter = when (filter) { "all" -> !client.blocked; "blocked" -> client.blocked; else -> !client.blocked && client.group == filter }
            inFilter && (query.isEmpty() || client.name.contains(query, true) || (digits.isNotEmpty() && query.none(Char::isLetter) && client.phone.filter(Char::isDigit).contains(digits)))
        }
    }

    /** The server's counts when it sent them; otherwise counted here. */
    fun count(key: String): Int = store.counts?.of(key) ?: when (key) {
        "all" -> store.items.count { !it.blocked }
        "blocked" -> store.items.count { it.blocked }
        else -> store.items.count { !it.blocked && it.group == key }
    }

    fun showsNoClients(filter: String, search: String) = store.items.isEmpty() && filter == "all" && search.isBlank()

    /** The client whose phone is "+7" followed by these ten [digits]. */
    fun duplicateOf(digits: String): Client? = store.items.firstOrNull { it.phone.filter(Char::isDigit) == "7$digits" }

    fun load(): Job? = store.load()

    fun loadCard(id: String): Job? = store.loadCard(id)

    /** Loads the client's visits into the booking list. */
    fun loadVisits(id: String): Job? = bookings.loadClientVisits(id)

    /** The client's loaded bookings. */
    fun visits(id: String): List<Event> = bookings.events.filter { it.clientId == id && it.kind == "booking" }

    /** Starts a booking draft for [client] with [services] today; the caller then opens the form through the router. */
    fun startBooking(client: Client, services: List<Service> = emptyList()) =
        newAppointment.open(client, today().toString(), null, services)

    /** A past visit's services at the current catalog's duration and price, for "Repeat". */
    fun repeatServices(event: Event): List<Service> = newAppointment.repeatServices(event)

    suspend fun groupsPage(preview: ClientGroupSettings? = null): ClientGroupsPage = store.groupsPage(preview)

    fun saveGroups(settings: ClientGroupSettings, onSaved: () -> Unit) =
        store.saveGroups(settings) { onSaved(); requests.showBanner("banner.settingsSaved") }

    /** The dialog adds the client and closes without a banner. */
    fun addClient(client: Client, onSaved: () -> Unit) =
        store.create(client.copy(name = client.name.trim(), phone = normalizePhone(client.phone)!!), onSaved)

    /** A contact picked on the phone: [digits] are the ten digits after "+7". */
    fun addContact(name: String, digits: String, onSaved: () -> Unit) =
        store.create(Client(name = name.trim(), phone = "+7$digits")) { onSaved(); requests.showBanner("banner.clientAdded") }

    fun saveNote(client: Client, note: String, onSaved: () -> Unit) =
        store.update(client.id, ClientUpdate(client.name, client.phone, note.trim())) { onSaved(); requests.showBanner("banner.noteSaved") }

    /** [phone] is what the field holds; it must normalize. */
    fun saveDetails(client: Client, name: String, phone: String, note: String, onSaved: () -> Unit) {
        val normalized = normalizePhone(phone) ?: return
        store.update(client.id, ClientUpdate(name.trim(), normalized, note.trim())) { onSaved(); requests.showBanner("banner.clientUpdated") }
    }

    fun saveDiscount(client: Client, discount: ClientDiscount?, onSaved: () -> Unit) =
        store.setDiscount(client.id, discount) { onSaved(); requests.showBanner(if (discount == null) "banner.discountRemoved" else "banner.discountSaved") }

    fun setBlocked(client: Client, blocked: Boolean) = store.setBlocked(client.id, blocked) {
        requests.showBanner(if (blocked) "banner.clientBlocked" else "banner.clientUnblocked")
        store.loadCard(client.id)
    }
    /** Deletes the client, then [onDeleted] leaves the card. */
    fun delete(client: Client, onDeleted: () -> Unit) = store.delete(client.id) {
        requests.showBanner("banner.clientDeleted")
        onDeleted()
    }
}

@Composable fun clientsViewModel(dependencies: AppDependencies): ClientsViewModel =
    viewModel(factory = viewModelFactory { initializer { ClientsViewModel(dependencies.clients, dependencies.bookings, dependencies.newAppointment, dependencies.session) } })
