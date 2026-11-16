package kz.masterapp.android.features.appupdate

import android.content.SharedPreferences
import androidx.compose.runtime.*
import kotlinx.coroutines.*
import kotlinx.serialization.encodeToString
import kz.masterapp.core.*

interface AppUpdateRepository {
    suspend fun configuration(version: String): AppUpdateResponse
}
class ApiAppUpdateRepository(private val api: Api) : AppUpdateRepository {
    override suspend fun configuration(version: String) = api.appConfig(version)
}

/**
 * Installation-wide update gate, independent of account state. [version] is the canonical installed version
 * ([canonicalAppVersion]); [scopeKey] separates API environments in the preferences.
 */
class AppUpdateViewModel(
    private val repository: AppUpdateRepository?,
    private val prefs: SharedPreferences,
    private val version: String,
    private val scopeKey: String,
    private val clock: () -> Long = android.os.SystemClock::elapsedRealtime,
) {
    var checked by mutableStateOf(repository == null); private set
    var offer by mutableStateOf<AppUpdateOffer?>(null); private set
    private var loading = false
    /** The last answer from the server; a failed request leaves it alone, so the next resume asks again. */
    private var lastCheck: Long? = null

    suspend fun check() {
        val repository = repository ?: return
        if (loading || lastCheck?.let { clock() - it < 60_000 } == true) return
        loading = true
        val key = "$scopeKey:cache:$version"
        try {
            val response = withTimeout(5000) { repository.configuration(version) }
            prefs.edit().putString(key, wireJson.encodeToString(response)).apply()
            lastCheck = clock()
            apply(response)
        } catch (e: Exception) {
            if (e is CancellationException && e !is TimeoutCancellationException) throw e
            prefs.getString(key, null)?.let { runCatching { apply(wireJson.decodeFromString<AppUpdateResponse>(it)) } }
        } finally { loading = false; checked = true }
    }
    internal fun apply(response: AppUpdateResponse) {
        val value = response.update
        val url = value?.storeUrl?.let { runCatching { java.net.URI(it) }.getOrNull() }
        offer = if (value == null || value.mode !in listOf("required", "optional") || url?.scheme != "https" || url.host != "play.google.com") null
            else if (value.mode == "optional" && prefs.getStringSet("$scopeKey:skipped", emptySet())!!.contains(value.targetVersion)) null else value
    }
    fun skip() {
        val value = offer ?: return
        if (value.mode != "optional") return
        val skipped = prefs.getStringSet("$scopeKey:skipped", emptySet())!!.toMutableSet()
        skipped.add(value.targetVersion)
        prefs.edit().putStringSet("$scopeKey:skipped", skipped).apply()
        offer = null
    }
}
