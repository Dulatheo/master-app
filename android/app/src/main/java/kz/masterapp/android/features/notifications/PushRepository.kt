package kz.masterapp.android.features.notifications

import kz.masterapp.core.*

/** Push devices, push settings and the "read" mark of a tapped push, in feature terms (docs/push-notifications.md). */
interface PushRepository {
    suspend fun registerDevice(token: String)
    suspend fun removeDevice()
    suspend fun settings(): PushSettings
    suspend fun saveSettings(settings: PushSettings): PushSettings
    /** Marks one notification read and returns how many stay unread. */
    suspend fun markRead(id: String): Int
    /** One visit in any status. */
    suspend fun booking(id: String): Event
    suspend fun reportDevice(info: DeviceInfo)
}

class ApiPushRepository(private val api: Api) : PushRepository {
    override suspend fun registerDevice(token: String) { api.registerPushDevice(token) }
    override suspend fun removeDevice() { api.removePushDevice() }
    override suspend fun settings(): PushSettings = api.pushSettings()
    override suspend fun saveSettings(settings: PushSettings): PushSettings = api.savePushSettings(settings)
    override suspend fun markRead(id: String): Int = api.markNotificationRead(id)
    override suspend fun booking(id: String): Event = api.booking(id)
    override suspend fun reportDevice(info: DeviceInfo) { api.reportDevice(info) }
}
