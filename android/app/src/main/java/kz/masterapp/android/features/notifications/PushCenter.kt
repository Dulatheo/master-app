package kz.masterapp.android.features.notifications

import android.content.SharedPreferences
import android.os.Bundle
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.AuthSession
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.core.*
import java.time.Instant
import java.time.ZoneId

/** A tapped push, from the extras `PushMessagingService` put on its intent (docs/push-notifications.md). */
data class PushTap(val type: String, val notificationId: String?, val eventId: String?) {
    /** Cancellations and confirmations open the visit; a new booking or request opens Home. */
    val opensVisit: Boolean get() = type != "booking_request"

    companion object {
        const val TYPE = "push.type"
        const val NOTIFICATION = "push.notificationId"
        const val EVENT = "push.eventId"
        private val types = setOf("booking_request", "request_cancelled", "booking_cancelled", "booking_confirmed")
        private val uuid = Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")

        /** Ids that are not UUIDs are dropped, so nothing else reaches a request path. */
        fun of(type: String?, notificationId: String?, eventId: String?): PushTap? =
            type?.takeIf { it in types }?.let { PushTap(it, notificationId?.takeIf(uuid::matches), eventId?.takeIf(uuid::matches)) }

        fun from(extras: Bundle?): PushTap? = extras?.let { of(it.getString(TYPE), it.getString(NOTIFICATION), it.getString(EVENT)) }
    }
}

/** What push needs from the phone; `AndroidPushPlatform` is the real one, tests pass their own. */
interface PushPlatform {
    /** False when the master turned notifications off for the app (or has not allowed them on Android 13+). */
    fun notificationsEnabled(): Boolean
    /** Android 13+ asks for the permission at runtime; older versions have it from the install. */
    val asksPermission: Boolean
    /** The FCM token, or null when Firebase is not configured for this build or the token is unavailable. */
    suspend fun token(): String?
    /** Removes the shown notifications (and with them the launcher dot). */
    fun clearShown()
    fun deviceInfo(): DeviceInfo
}

/**
 * Push notifications on this phone: the FCM token for the session, removing it when the master turns
 * notifications off, the phone's details, the push toggles, what a tap opens, and the "notifications are
 * off" banner on Home. The permission is read from the system on every return to the app, and the
 * banner's "show again after" date is kept in [prefs]: both stay on the phone. iOS does the same
 * (`PushCenter.swift`).
 */
class PushCenter(
    private val session: AuthSession,
    private val repository: PushRepository?,
    private val router: AppRouter,
    private val bookings: BookingsStore,
    private val history: HistoryStore,
    private val prefs: SharedPreferences,
    private val platform: PushPlatform,
) {
    /** The system permission is off. */
    var permissionOff by mutableStateOf(false); private set
    /** The master closed the banner; it stays hidden until then. */
    var bannerHiddenUntil by mutableStateOf(prefs.getLong(HIDDEN_UNTIL, 0L).takeIf { it > 0 }?.let(Instant::ofEpochMilli)); private set
    /** The visit sheet a tap asked for. */
    var openedVisit by mutableStateOf<Event?>(null)
    var settings by mutableStateOf(PushSettings()); private set
    var settingsLoaded by mutableStateOf(false); private set

    private var pendingTap: PushTap? = null
    private var ready = false
    /** A [sessionReady] pass is running; a call meanwhile makes it run once more. */
    internal var refreshing = false; private set
    private var refreshAgain = false
    private var reportedEpoch: Int? = null
    /** The latest FCM token. */
    private var deviceToken: String? = null
    /** One device request at a time; a change meanwhile makes the running pass look again. */
    private var syncing = false
    private var syncAgain = false

    private val signedIn: Boolean get() = session.signedIn && session.api?.session != null

    /** Which session a piece of work started in; anything that answers after it changed is dropped. */
    private data class SessionMark(val epoch: Int, val master: String?)
    private val mark: SessionMark get() = SessionMark(session.epoch, session.api?.session?.masterId)
    private fun isCurrent(start: SessionMark) = signedIn && mark == start

    // Banner

    /** Shown while the permission is off, unless the master closed it less than a month ago. */
    fun showsBanner(now: Instant = Instant.now()): Boolean = permissionOff && bannerHiddenUntil?.let { !now.isBefore(it) } != false

    /** ✕ on the banner: hidden for one month. */
    fun dismissBanner(now: Instant = Instant.now()) {
        val until = now.atZone(ZoneId.systemDefault()).plusMonths(1).toInstant()
        bannerHiddenUntil = until
        prefs.edit().putLong(HIDDEN_UNTIL, until.toEpochMilli()).apply()
    }

    /** The app asked for the Android 13+ permission once; after that the banner speaks for it. */
    val shouldAskPermission: Boolean get() = platform.asksPermission && !prefs.getBoolean(ASKED, false) && !platform.notificationsEnabled()

    fun permissionAsked() { prefs.edit().putBoolean(ASKED, true).apply(); sessionReady() }

    // Session

    /**
     * The tabs are up for a signed-in master (after sign-in, a restore, or a return to the app): reports the
     * phone once per session, reads the toggles, follows the permission, and opens a tap that came before.
     */
    fun sessionReady() {
        val repo = repository ?: return
        if (!signedIn) return
        // A return to the app while a pass runs is not lost: the pass runs once more with what changed.
        if (refreshing) { refreshAgain = true; return }
        refreshing = true
        session.scope.launch {
            try {
                do {
                    refreshAgain = false
                    readyPass(repo)
                } while (refreshAgain && signedIn)
            } finally { refreshing = false }
        }
    }

    private suspend fun readyPass(repo: PushRepository) {
        ready = true
        val start = mark
        // Counted only once the server took it, so a failed report is sent again on the next return.
        if (reportedEpoch != start.epoch && quietly { repo.reportDevice(platform.deviceInfo()) } != null && isCurrent(start)) {
            reportedEpoch = start.epoch
        }
        if (!settingsLoaded) readSettings(repo)
        refreshPermission(repo)
        if (!isCurrent(start)) return
        pendingTap?.let { pendingTap = null; handle(repo, it) }
    }

    /** Sign-out or a 401: the server already dropped this session's device. */
    fun sessionDidEnd() {
        ready = false; reportedEpoch = null; pendingTap = null; openedVisit = null
        settings = PushSettings(); settingsLoaded = false
        prefs.edit().putBoolean(REGISTERED, false).apply()
        platform.clearShown()
    }

    // Permission and token

    private suspend fun refreshPermission(repo: PushRepository) {
        val enabled = platform.notificationsEnabled()
        permissionOff = !enabled && (!platform.asksPermission || prefs.getBoolean(ASKED, false))
        if (enabled) platform.token()?.let { deviceToken = it }
        syncDevice(repo)
    }

    /** FCM issued a new token while the app runs. */
    fun tokenChanged(token: String) {
        val repo = repository ?: return
        deviceToken = token
        if (!signedIn) return
        session.scope.launch { syncDevice(repo) }
    }

    /**
     * Brings the server in line with the permission: the token is stored while it is on, and removed once it is
     * off. Requests never overlap, so a late registration cannot outlive a removal (or the other way round): a
     * token or permission change during a request makes the pass run again with the latest state.
     */
    private suspend fun syncDevice(repo: PushRepository) {
        if (syncing) { syncAgain = true; return }
        syncing = true
        try {
            do {
                syncAgain = false
                if (!signedIn) return
                val start = mark
                val token = deviceToken
                if (platform.notificationsEnabled()) {
                    if (token == null) continue
                    // Set before the request: if the server stored the token but the answer was lost, a later
                    // revoke still removes it (the DELETE is harmless when there is nothing to remove).
                    prefs.edit().putBoolean(REGISTERED, true).apply()
                    quietly { repo.registerDevice(token) }
                } else if (prefs.getBoolean(REGISTERED, false)) {
                    if (quietly { repo.removeDevice() } != null && isCurrent(start)) prefs.edit().putBoolean(REGISTERED, false).apply()
                }
            } while (syncAgain)
        } finally { syncing = false }
    }

    // Toggles

    /** Saves both toggles with the UI held busy; a failure shows in the shared error dialog. */
    fun saveSettings(next: PushSettings, onSaved: () -> Unit) {
        val repo = repository ?: return
        session.save { applySettings(repo.saveSettings(next)); onSaved() }
    }

    /** The settings screen opened before the toggles arrived. */
    fun loadSettings() {
        val repo = repository ?: return
        if (settingsLoaded || !signedIn) return
        session.scope.launch { readSettings(repo) }
    }

    /**
     * Through the session's read rules: an answer from before a save is read again, and one from another session
     * is dropped, so it can neither undo a save nor show the previous master's toggles.
     */
    private suspend fun readSettings(repo: PushRepository) {
        quietRead { session.read("push-settings") { repo.settings() } }?.let(::applySettings)
    }

    private fun applySettings(value: PushSettings) { settings = value; settingsLoaded = true }

    // Taps

    /** A push was tapped. Before the tabs are up (a cold start) it waits for [sessionReady]. */
    fun didTap(tap: PushTap) {
        val repo = repository
        if (repo == null || !ready || !signedIn) { pendingTap = tap; return }
        session.scope.launch { handle(repo, tap) }
    }

    /** A push arrived while the app is open: the lists catch up. */
    fun didReceiveInForeground() { if (signedIn && session.workspace != null) session.refresh() }

    /** The notifications tab is open: the master has seen them. */
    fun inboxOpened() = platform.clearShown()

    private suspend fun handle(repo: PushRepository, tap: PushTap) {
        val start = mark
        tap.notificationId?.let { id -> quietly { repo.markRead(id) } }
        if (!isCurrent(start)) return
        val eventId = tap.eventId
        if (!tap.opensVisit || eventId == null) {
            router.selectTab(0)
            session.refresh()
            return
        }
        // The visit is usually loaded already; only one that is not is read from the server.
        val known = bookings.events.firstOrNull { it.id == eventId } ?: history.items.firstOrNull { it.id == eventId }
        // Read through the session's rules: a visit of the master who signed out never reaches the next one.
        val event = known ?: quietRead { session.read("push-booking:$eventId") { repo.booking(eventId) } }
            ?.takeIf { isCurrent(start) }?.also { bookings.upsert(it) } ?: return
        openedVisit = event
    }

    /** Push work is in the background: a failure never shows an error, the next return to the app retries. */
    private suspend fun <T> quietly(block: suspend () -> T): T? =
        try { block() } catch (e: CancellationException) { throw e } catch (e: Exception) { null }

    /** A session read that was superseded (a save, another session) gives null instead of ending the caller. */
    private suspend fun <T> quietRead(block: suspend () -> T): T? =
        try { block() } catch (e: CancellationException) { if (!currentCoroutineContext().isActive) throw e; null }
        catch (e: Exception) { null }

    private companion object {
        const val HIDDEN_UNTIL = "pushBannerHiddenUntil"
        const val ASKED = "pushPermissionAsked"
        const val REGISTERED = "pushDeviceRegistered"
    }
}
