package kz.masterapp.android.features.appupdate

import android.content.SharedPreferences
import androidx.compose.runtime.*
import androidx.lifecycle.ViewModel
import kotlinx.coroutines.*
import kotlinx.serialization.encodeToString
import kz.masterapp.core.*

interface AppUpdateRepository {
    suspend fun configuration(version: String): AppUpdateResponse
}
class ApiAppUpdateRepository(private val api: Api) : AppUpdateRepository {
    override suspend fun configuration(version: String) = api.appConfig(version)
}

class AppUpdateViewModel(private val api: Api?, private val prefs: SharedPreferences, private val version: String) : ViewModel() {
    var checked by mutableStateOf(false); private set
    var offer by mutableStateOf<AppUpdateOffer?>(null); private set
    private val repository = api?.let(::ApiAppUpdateRepository)
    private var loading = false
    private var lastCheck = 0L
    private val scopeKey = "appUpdate:${api?.baseUrl}"
    suspend fun check() {
        if (loading || (checked && android.os.SystemClock.elapsedRealtime() - lastCheck < 60_000)) return
        loading = true
        val key = "$scopeKey:cache:$version"
        try {
            val response = withTimeout(5000) { repository?.configuration(version) ?: AppUpdateResponse() }
            prefs.edit().putString(key, wireJson.encodeToString(response)).apply()
            apply(response)
        } catch (e: Exception) {
            if (e is CancellationException && e !is TimeoutCancellationException) throw e
            prefs.getString(key, null)?.let { runCatching { apply(wireJson.decodeFromString<AppUpdateResponse>(it)) } }
        } finally { loading = false; checked = true; lastCheck = android.os.SystemClock.elapsedRealtime() }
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
