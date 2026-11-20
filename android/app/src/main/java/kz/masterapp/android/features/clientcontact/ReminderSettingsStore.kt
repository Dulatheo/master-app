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
import kz.masterapp.core.ReminderSettings

/** When the WhatsApp reminder goes out by default (`GET/PUT /v1/reminder-settings`), as on iOS (`ReminderSettingsStore.swift`). */
interface ReminderSettingsRepository {
    suspend fun load(): ReminderSettings
    suspend fun save(settings: ReminderSettings): ReminderSettings
}

class ApiReminderSettingsRepository(private val api: Api) : ReminderSettingsRepository {
    override suspend fun load(): ReminderSettings = api.reminderSettings()
    override suspend fun save(settings: ReminderSettings): ReminderSettings = api.saveReminderSettings(settings)
}

/** The master's default reminder time, for the booking settings and the new booking form. */
class ReminderSettingsStore(private val session: AuthSession, private val repository: ReminderSettingsRepository?) {
    /** Two hours before until the server's value arrives, as the server assumes. */
    var lead by mutableStateOf("hours2")
        private set
    var loaded by mutableStateOf(false)
        private set

    /**
     * Read afresh each time. The previous value is dropped first, so one of an earlier session (another master)
     * is never shown or edited, even when this read fails.
     */
    fun load() {
        lead = "hours2"; loaded = false
        val repo = repository ?: return
        session.scope.launch {
            val settings = try { session.read("reminder-settings") { repo.load() } }
                catch (e: CancellationException) { if (!currentCoroutineContext().isActive) throw e; null }
                catch (e: Exception) { null }
            settings?.let { lead = it.lead; loaded = true }
        }
    }

    /** Saves with the UI held busy; a failure shows in the shared error dialog. */
    fun save(next: String) {
        val repo = repository ?: return
        session.save { lead = repo.save(ReminderSettings(next)).lead; loaded = true }
    }
}
