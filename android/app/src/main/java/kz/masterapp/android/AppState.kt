package kz.masterapp.android

import android.app.Application
import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.encodeToString
import kz.masterapp.core.*
import java.security.KeyStore
import java.security.MessageDigest
import java.time.Instant
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Only encrypted, server-scoped session envelopes are persisted; excluded from Android backup. */
class SecureSessions(context: Context) : SessionStore {
    private val prefs = context.getSharedPreferences("sessions", Context.MODE_PRIVATE)
    private val alias = "masterapp.session.v1"
    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(alias, null) as? SecretKey)?.let { return it }
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore").apply {
            init(KeyGenParameterSpec.Builder(alias, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM).setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }
    private fun storageKey(server: String) = MessageDigest.getInstance("SHA-256").digest(server.toByteArray()).joinToString("") { "%02x".format(it) }
    override fun read(server: String): Session? {
        val encrypted = prefs.getString(storageKey(server), null) ?: return null
        return try {
            val parts = encrypted.split(':')
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
            cipher.updateAAD(server.toByteArray())
            wireJson.decodeFromString<Session>(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)).decodeToString())
        } catch (e: Exception) { throw ApiFailure(key = "backend.keychain") }
    }
    override fun write(server: String, session: Session?) {
        try {
            val editor = prefs.edit()
            if (session == null) editor.remove(storageKey(server)) else {
                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                cipher.init(Cipher.ENCRYPT_MODE, key()); cipher.updateAAD(server.toByteArray())
                val data = cipher.doFinal(wireJson.encodeToString(session).toByteArray())
                editor.putString(storageKey(server), Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" + Base64.encodeToString(data, Base64.NO_WRAP))
            }
            if (!editor.commit()) throw IllegalStateException("Session storage failed")
        } catch (e: Exception) { throw ApiFailure(key = "backend.keychain") }
    }
}

class AppState @JvmOverloads constructor(
    app: Application,
    private val storage: SessionStore = SecureSessions(app),
    endpoint: String = BuildConfig.API_URL,
) : AndroidViewModel(app) {
    private val prefs = app.getSharedPreferences("preferences", Context.MODE_PRIVATE)
    val server = endpoint
    var language by mutableStateOf(prefs.getString("language", "ru")!!); private set
    /** Intro slides run once per install, before the first phone entry. */
    var introSeen by mutableStateOf(prefs.getBoolean("introSeen", false)); private set
    var api: Api? = null; private set
    var workspace by mutableStateOf<Workspace?>(null); private set
    var signedIn by mutableStateOf(false); private set
    var refreshing by mutableStateOf(false); private set
    var notifications by mutableStateOf<List<MasterNotification>>(emptyList()); private set
    var notificationCursor by mutableStateOf<String?>(null); private set
    var notificationsLoading by mutableStateOf(false); private set
    var notificationsLoaded by mutableStateOf(false); private set
    private var notificationGeneration = 0
    private var loadedNotificationFilter: String? = null
    var showBookingQr by mutableStateOf(false)
    var unreadNotificationCount by mutableIntStateOf(0); private set
    /** Booking requests still waiting for the master. Shown on the Requests filter. */
    var pendingRequestCount by mutableIntStateOf(0); private set
    val unreadNotifications: Boolean get() = unreadNotificationCount > 0
    fun markNotificationsRead() {
        val client = api ?: return
        viewModelScope.launch {
            try {
                client.markNotificationsRead()
                unreadNotificationCount = 0
                notifications = notifications.map { if (it.readAt == null) it.copy(readAt = it.createdAt) else it }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    /** A tap on a card. Confirm and decline mark the row read inside the same save. */
    fun markNotificationRead(id: String) {
        val current = notifications.find { it.id == id } ?: return
        if (current.readAt != null) return
        notifications = notifications.map { if (it.id == id) it.copy(readAt = it.createdAt) else it }
        if (unreadNotificationCount > 0) unreadNotificationCount -= 1
        val client = api ?: return
        viewModelScope.launch {
            try { client.markNotificationRead(id) } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    fun respondToRequest(notificationId: String, eventId: String, confirm: Boolean, clientName: String) {
        val wasUnread = notifications.any { it.id == notificationId && it.readAt == null }
        val wasPending = notifications.any { it.id == notificationId && it.event.status == "pending" }
        if (wasUnread) {
            notifications = notifications.map { if (it.id == notificationId) it.copy(readAt = it.createdAt) else it }
            if (unreadNotificationCount > 0) unreadNotificationCount -= 1
        }
        if (wasPending && pendingRequestCount > 0) pendingRequestCount -= 1
        notifications = notifications.map {
            if (it.id == notificationId) it.copy(event = it.event.copy(status = if (confirm) "scheduled" else "cancelled")) else it
        }
        mutate({ api ->
            api.markNotificationRead(notificationId)
            if (confirm) api.confirm(eventId) else api.cancel(eventId)
        }) { showBanner(if (confirm) "notifications.confirmedToast" else "notifications.declinedToast", args = if (confirm) listOf(clientName) else emptyList()) }
    }
    /** Replaces the feed, or appends the next page. A newer request wins if the filter changes mid-flight. */
    fun loadNotifications(filter: String, reset: Boolean = true) {
        val client = api ?: return
        if (!reset && (notificationsLoading || notificationCursor == null)) return
        val cursor = if (reset) null else notificationCursor
        val generation = ++notificationGeneration
        if (reset && loadedNotificationFilter != filter) {
            notifications = emptyList()
            notificationCursor = null
            notificationsLoaded = false
        }
        notificationsLoading = true
        viewModelScope.launch {
            try {
                val page = client.notifications(filter, cursor)
                if (generation != notificationGeneration) return@launch
                notifications = if (reset) page.items else (notifications + page.items).distinctBy { it.id }
                notificationCursor = page.nextCursor
                unreadNotificationCount = page.unreadCount
                pendingRequestCount = page.pendingCount
                loadedNotificationFilter = filter
                notificationsLoaded = true
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
            finally { if (generation == notificationGeneration) notificationsLoading = false }
        }
    }
    var busy by mutableStateOf(false); private set
    var error by mutableStateOf<ApiFailure?>(null)
    var notice by mutableStateOf<String?>(null)
    /** Success banner at the top of the screen; see SuccessBanner.kt. */
    var banner by mutableStateOf<Banner?>(null)
    /** Quick-create sheet over the calendar timeline (TimelineCreate.kt). */
    var timelineDraft by mutableStateOf<TimelineDraft?>(null)
    /** A just-created timeline block glows for a moment. */
    var timelineHighlight by mutableStateOf<String?>(null)
    fun highlightTimeline(id: String) {
        timelineHighlight = id
        viewModelScope.launch { kotlinx.coroutines.delay(2600); if (timelineHighlight == id) timelineHighlight = null }
    }
    fun showBanner(key: String, subtitle: String? = null, dark: Boolean = false, action: (() -> Unit)? = null, args: List<Any> = emptyList()) {
        banner = Banner(System.nanoTime(), key, subtitle, dark, action, args)
        successHaptic(getApplication())
    }
    var challenge by mutableStateOf<Challenge?>(null); private set
    var phone by mutableStateOf(""); private set
    var retryAt by mutableStateOf(Instant.EPOCH); private set
    var tab by mutableIntStateOf(0)
    var route by mutableStateOf("main")
    /** Opens More → Appointment settings, including from share/QR when booking is off. */
    var bookingSettings by mutableStateOf(false)
    /** Opens More → Appointment history. */
    var history by mutableStateOf(false)
    var editProfile by mutableStateOf(Profile())
    var profileStep by mutableIntStateOf(0)
    var photoProcessing by mutableStateOf(false); private set
    var booking by mutableStateOf(BookingDraft())
    var scheduleDay by mutableStateOf(today().toString())
    var selectedClient by mutableStateOf<String?>(null)
    // Installs that were already signed in before the intro existed skip it.
    init { connect(); if (signedIn) { if (!introSeen) finishIntro(); refresh() } }
    private fun connect() {
        try {
            api = Api(server, BuildConfig.DEBUG, storage, debugLog = if (BuildConfig.DEBUG) ({ message ->
                message.chunked(3000).forEach { android.util.Log.d("MasterAppAPI", it) }
            }) else null)
            signedIn = api?.session != null
        }
        catch (e: ApiFailure) { error = e; api = null; signedIn = false }
    }
    fun finishIntro() { introSeen = true; prefs.edit().putBoolean("introSeen", true).apply() }
    fun chooseLanguage(value: String) { language = value; prefs.edit().putString("language", value).apply() }
    fun fail(t: Throwable) {
        error = t as? ApiFailure ?: ApiFailure(key = "backend.requestFailed")
        if (api?.session == null && signedIn) { signedIn = false; workspace = null; route = "main"; booking = BookingDraft(); editProfile = Profile() }
    }
    private fun run(block: suspend (Api) -> Unit) {
        if (busy) return
        val client = api ?: kotlin.run { error = ApiFailure(key = "android.serverInvalid"); return }
        busy = true
        writes++
        viewModelScope.launch { try { block(client) } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) } finally { busy = false } }
    }
    /**
     * Pull-to-refresh is a read: it must not wait for or block `busy`, and a
     * cold server or a dropped connection gets one quiet retry before an error.
     */
    fun refresh() {
        if (refreshing) return
        val client = api ?: kotlin.run { error = ApiFailure(key = "android.serverInvalid"); return }
        refreshing = true
        val writesBefore = writes
        viewModelScope.launch {
            try {
                val incoming = try { client.workspace() } catch (e: ApiFailure) {
                    if (e.status != 0 || e.key != "backend.connection") throw e
                    kotlinx.coroutines.delay(1500)
                    client.workspace()
                }
                // A write that started meanwhile reloads on its own; this snapshot may predate it.
                if (writes == writesBefore && !busy) apply(incoming)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) } finally { refreshing = false }
        }
    }
    private var writes = 0
    private suspend fun reload(api: Api) = apply(api.workspace())
    private fun apply(incoming: Workspace) {
        val keepRegistrationDraft = workspace?.master?.id == incoming.master.id &&
            workspace?.master?.profileComplete == false && route == "profile"
        workspace = incoming
        if (!incoming.master.profileComplete) {
            if (!keepRegistrationDraft) { editProfile = incoming.master.profile; profileStep = 0 }
            route = "profile"
        }
    }
    fun requestCode(value: String) {
        val normalized = normalizePhone(value) ?: kotlin.run { error = ApiFailure(key = "addClient.phoneRequired"); return }
        run { api -> val next = api.requestCode(normalized); phone = normalized; challenge = next; retryAt = Instant.now().plusSeconds(next.retryAfterSeconds.toLong()) }
    }
    fun resetChallenge() { challenge = null }
    fun verify(code: String) = run { api ->
        val current = challenge ?: throw ApiFailure(key = "backend.requestCodeAgain")
        api.verify(current.challengeId, code); signedIn = true; challenge = null; reload(api)
    }
    fun logout() = run { api ->
        api.logout(); showBookingQr = false; bookingSettings = false; history = false
        notifications = emptyList(); notificationCursor = null; unreadNotificationCount = 0; pendingRequestCount = 0; notificationsLoaded = false; loadedNotificationFilter = null; notificationGeneration++
        signedIn = false; workspace = null; route = "main"; tab = 0; editProfile = Profile(); booking = BookingDraft(); selectedClient = null
    }
    /** Report a committed mutation separately from a failed subsequent refresh. */
    fun mutate(action: suspend (Api) -> Unit, onSuccess: () -> Unit = {}) = run { api ->
        action(api); onSuccess()
        try { reload(api) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            if (e is ApiFailure && e.status == 401) fail(e) else notice = "backend.savedRefreshFailed"
        }
    }
    fun openProfile(step: Int = 0) { editProfile = workspace!!.master.profile; profileStep = step; route = "profile" }
    fun importAvatar(uri: android.net.Uri) {
        // Returning from the system picker can overlap the ON_RESUME refresh.
        if (photoProcessing) return
        photoProcessing = true
        viewModelScope.launch {
            try {
                val data = preparePhoto(getApplication(), uri)
                editProfile = editProfile.copy(photos = editProfile.photos.copy(avatar = Photo(data = data)))
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { error = ApiFailure(key = "backend.photoInvalid") }
            finally { photoProcessing = false }
        }
    }
    /** Saved immediately and only for this master, independent of the profile draft. */
    fun addCustomService(name: String, onAdded: (CustomService) -> Unit = {}) = run { api ->
        val created = api.createCustomService(name.trim())
        workspace = workspace?.let { w -> w.copy(customServices = w.customServices.filterNot { it.id == created.id } + created) }
        onAdded(created)
    }
    fun deleteCustomService(id: String) = run { api ->
        try { api.deleteCustomService(id) } catch (e: ApiFailure) { if (e.status != 404) throw e }
        workspace = workspace?.let { w -> w.copy(customServices = w.customServices.filterNot { it.id == id }) }
    }
    /** The first save finishes registration and shows the "all set" screen; later saves are profile edits. */
    var pendingAddressChange by mutableStateOf<Pair<Profile, AddressPreview>?>(null)
    private var addressSaveStaysInEditor = false
    fun saveProfile(confirmationToken: String? = null, stayInEditor: Boolean = false) {
        if (busy) return
        if (pendingAddressChange == null) addressSaveStaysInEditor = stayInEditor
        val finishesRegistration = workspace?.master?.profileComplete == false
        run { api ->
            val keepEditor = addressSaveStaysInEditor
            val before = workspace?.master?.profile
            val editsHours = profileStep == 3
            try {
                val draft = pendingAddressChange?.first ?: editProfile
                val preview = api.previewProfile(draft)
                if (preview.affected.isNotEmpty() && confirmationToken != preview.token) {
                    pendingAddressChange = draft to preview
                    return@run
                }
                val result = api.profile(draft, confirmationToken)
                workspace = workspace?.let { it.copy(master = it.master.copy(profile = result.profile, profileComplete = true)) }
                editProfile = result.profile
                pendingAddressChange = null
                val bannerKey = when {
                    finishesRegistration || before == null -> null
                    editsHours -> "banner.hoursUpdated"
                    before.workplaces != result.profile.workplaces || before.defaultWorkplaceId != result.profile.defaultWorkplaceId ->
                        listChangeKey(before.workplaces.orEmpty(), result.profile.workplaces.orEmpty(), { it.id }, "address")
                    else -> null
                }
                if (finishesRegistration) route = "welcome" else {
                    if (!keepEditor) route = "main"
                    if (bannerKey != null) showBanner(bannerKey) else notice = "android.saved"
                }
                reload(api)
            } catch (error: Exception) {
                if (keepEditor) { editProfile = workspace!!.master.profile; pendingAddressChange = null }
                throw error
            }
        }
    }
    /** Settings service changes persist immediately without leaving the list. */
    /** Marks a finished visit as a no-show, or restores it as completed. */
    fun setNoShow(id: String, noShow: Boolean, onDone: () -> Unit = {}) = mutate({ it.attendance(id, noShow) }, onDone)
    /** Brings back a cancelled booking that has not started, if its time is still free. */
    fun restoreBooking(id: String, onDone: () -> Unit = {}) = mutate({ it.restore(id) }, onDone)
    /** [onSaved] runs after the server accepted the list (e.g. to select a new service in a booking). */
    fun saveServices(services: List<Service>, onSaved: () -> Unit = {}) = run { api ->
        val current = workspace?.master?.profile ?: return@run
        val result = api.profile(current.copy(services = services))
        workspace = workspace?.let { it.copy(master = it.master.copy(profile = result.profile)) }
        editProfile = result.profile
        showBanner(listChangeKey(current.services, services, { it.id }, "service"))
        onSaved()
    }
    fun openBooking(client: Client? = null, day: String = today().toString(), start: String? = null) {
        booking = BookingDraft(client = client, day = day, start = start); route = "booking"
    }
}

data class BookingDraft(
    val client: Client? = null, val newClient: Client = Client(), val isNew: Boolean = false,
    val services: List<Service> = emptyList(), val day: String = today().toString(), val start: String? = null,
    val note: String = "", val repeatCount: Int = 1, val remindClient: Boolean = false,
)
