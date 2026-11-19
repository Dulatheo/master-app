package kz.masterapp.android.features.clientcontact

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kz.masterapp.android.shared.AuthSession
import kz.masterapp.core.Api
import kz.masterapp.core.ClientContact

/** The "Message me" button in the clients' WhatsApp reminders (`GET/PUT /v1/client-contact`), as on iOS. */
interface ClientContactRepository {
    suspend fun load(): ClientContact
    suspend fun save(contact: ClientContact): ClientContact
}

class ApiClientContactRepository(private val api: Api) : ClientContactRepository {
    override suspend fun load(): ClientContact = api.clientContact()
    override suspend fun save(contact: ClientContact): ClientContact = api.saveClientContact(contact)
}

/** The server's setting for Booking settings → "Write to the master" in reminders; null until it arrives. */
class ClientContactStore(private val session: AuthSession, private val repository: ClientContactRepository?) {
    var contact by mutableStateOf<ClientContact?>(null)
        private set

    /** Through the session's read rules, so an answer from before a save or another session is dropped. */
    fun load() {
        val repo = repository ?: return
        session.scope.launch {
            val loaded = try { session.read("client-contact") { repo.load() } }
                catch (e: CancellationException) { if (!currentCoroutineContext().isActive) throw e; null }
                catch (e: Exception) { null }
            loaded?.let { contact = it }
        }
    }

    /** Saves with the UI held busy; a failure shows in the shared error dialog. [banner]: "Saved" after a new number. */
    fun save(next: ClientContact, banner: Boolean) {
        val repo = repository ?: return
        session.save { contact = repo.save(next); if (banner) session.showBanner("clientContact.saved") }
    }

    fun reset() { contact = null }
}
