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
    /** Dates with a scheduled visit, drawn as calendar dots. Cached per master. */
    var markedDays by mutableStateOf<Set<String>>(emptySet()); private set
    var monthDone by mutableIntStateOf(0); private set
    var clientsLoaded by mutableStateOf(false); private set
    /** True only until the first client list arrives. A later refresh keeps the rows. */
    var clientsLoading by mutableStateOf(false); private set
    private var loadedDays by mutableStateOf<Set<String>>(emptySet())
    /** A day whose request failed. Until then a day missing from [loadedDays] is still loading. */
    var dayLoadFailed by mutableStateOf<String?>(null); private set
    private var dayJob: kotlinx.coroutines.Job? = null
    private var dayGeneration = 0
    private var activeDay: String? = null
    private var changedDays = emptySet<String>()
    fun refreshDayAfterSave(day: String) { changedDays = changedDays + day }
    private var sessionEpoch = 0
    private var clientsGeneration = 0
    private val readGenerations = mutableMapOf<String, Int>()
    private var historyLoaded = false
    var historyItems by mutableStateOf<List<Event>>(emptyList()); private set
    var historyCursor by mutableStateOf<String?>(null); private set
    var historyStats by mutableStateOf(HistoryStats()); private set
    var historyLoading by mutableStateOf(false); private set
    private var historyPeriod = "month"
    private var historyFilter = "all"
    private var historyGeneration = 0
    private var closedLoaded = false
    private var pageLoaded = false
    private var servicesLoaded = false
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
    /** Pending bookings for Home, loaded by their own request. */
    var pendingRequests by mutableStateOf<List<Event>>(emptyList()); private set
    private var pendingRequestsJob: kotlinx.coroutines.Job? = null
    private var pendingGeneration = 0
    /** Booking requests still waiting for the master. Shown on the Requests filter. */
    var pendingRequestCount by mutableIntStateOf(0); private set
    val unreadNotifications: Boolean get() = unreadNotificationCount > 0
    fun respondToRequest(notificationId: String, eventId: String, confirm: Boolean, clientName: String) {
        val wasPending = notifications.any { it.id == notificationId && it.event.status == "pending" }
        if (wasPending && pendingRequestCount > 0) pendingRequestCount -= 1
        notifications = notifications.map {
            if (it.id == notificationId) it.copy(event = it.event.copy(status = if (confirm) "scheduled" else "cancelled")) else it
        }
        mutate({ api ->
            if (confirm) api.confirm(eventId) else api.cancel(eventId)
        }) { showBanner(if (confirm) "notifications.confirmedToast" else "notifications.declinedToast", args = if (confirm) listOf(clientName) else emptyList()) }
    }
    /** Replaces the feed, or appends the next page. A newer request wins if the filter changes mid-flight. */
    /** Replaces Home's waiting list. A request already in flight is left to finish. */
    fun loadPendingRequests() {
        val client = api ?: return
        if (pendingRequestsJob?.isActive == true) return
        val generation = pendingGeneration
        pendingRequestsJob = viewModelScope.launch {
            try {
                val items = readCurrent(client, "booking-requests") { client.bookingRequests() }
                if (generation == pendingGeneration) pendingRequests = items
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) { fail(e) }
        }
    }
    fun dropPendingRequest(id: String) {
        pendingGeneration++
        pendingRequests = pendingRequests.filter { it.id != id }
    }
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
        if (api?.session == null && signedIn) { clearLoadedData(); signedIn = false; workspace = null; route = "main"; booking = BookingDraft(); editProfile = Profile() }
    }
    private fun run(block: suspend (Api) -> Unit) {
        if (busy) return
        val client = api ?: kotlin.run { error = ApiFailure(key = "android.serverInvalid"); return }
        busy = true
        writes++
        viewModelScope.launch { try { block(client) } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) } finally { writes++; busy = false } }
    }
    /**
     * Pull-to-refresh is a read: it must not wait for or block `busy`, and a
     * cold server or a dropped connection gets one quiet retry before an error.
     */
    fun refresh(day: String? = null) {
        if (refreshing) return
        val client = api ?: kotlin.run { error = ApiFailure(key = "android.serverInvalid"); return }
        refreshing = true
        val epoch = sessionEpoch
        client.session?.masterId?.let { markedDays = cachedMarkedDays(it) }
        viewModelScope.launch {
            try {
                val incoming = try { readCurrent(client, "home") { client.home() } } catch (e: ApiFailure) {
                    if (e.status != 0 || e.key != "backend.connection") throw e
                    kotlinx.coroutines.delay(1500)
                    readCurrent(client, "home") { client.home() }
                }
                // A write that started meanwhile reloads on its own; this snapshot may predate it.
                if (epoch == sessionEpoch) {
                    applyHome(incoming)
                    applyMarked(readCurrent(client, "marked-days") { client.markedDays() }, incoming.master.id)
                    when {
                        history -> loadHistory()?.join()
                        route == "client" -> { loadClients()?.join(); selectedClient?.let { loadClientVisits(it)?.join() } }
                        tab == 2 -> loadClients()?.join()
                        else -> (day ?: if (tab == 1) scheduleDay else activeDay)?.let {
                            if (it != incoming.day) ensureDay(it)?.join()
                        }
                    }
                    loadPendingRequests()
                }
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) } finally { refreshing = false }
        }
    }
    /** Read again after a concurrent write; never apply an older session or request. */
    private suspend fun <T> readCurrent(client: Api, key: String, request: suspend () -> T): T {
        val epoch = sessionEpoch
        val master = client.session?.masterId ?: throw CancellationException()
        while (busy && epoch == sessionEpoch) kotlinx.coroutines.delay(25)
        if (epoch != sessionEpoch || client.session?.masterId != master) throw CancellationException()
        val generation = (readGenerations[key] ?: 0) + 1
        readGenerations[key] = generation
        fun current() = epoch == sessionEpoch && client === api && client.session?.masterId == master && readGenerations[key] == generation
        while (current()) {
            while (busy && current()) kotlinx.coroutines.delay(25)
            if (!current()) break
            val revision = writes
            try {
                val result = request()
                if (!current()) break
                if (revision == writes && !busy) return result
            } catch (e: CancellationException) { throw e }
            catch (e: Exception) {
                if (e is ApiFailure && e.status == 401 && epoch == sessionEpoch && revision == writes) throw e
                if (!current()) break
                if (revision == writes && !busy) throw e
            }
        }
        throw CancellationException("Superseded read")
    }
    fun hasLoadedDay(day: String) = day in loadedDays
    fun selectHomeDay(day: String) {
        activeDay = day
        if (day != today().toString() || !hasLoadedDay(day)) ensureDay(day)
    }
    fun ensureDay(day: String): kotlinx.coroutines.Job? {
        val client = api ?: return null
        activeDay = day
        val generation = ++dayGeneration
        if (day !in loadedDays) dayLoadFailed = null
        dayJob?.cancel()
        return viewModelScope.launch {
            try { applyDay(readCurrent(client, "day:$day") { client.day(day) }) }
            catch (e: CancellationException) { throw e }
            catch (e: Exception) { if (generation == dayGeneration) { dayLoadFailed = day; fail(e) } }
        }.also { dayJob = it }
    }
    fun loadClients(): kotlinx.coroutines.Job? {
        val client = api ?: return null
        val generation = ++clientsGeneration
        if (!clientsLoaded) clientsLoading = true
        return viewModelScope.launch {
            try { applyClients(readCurrent(client, "clients") { client.clientList() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
            finally { if (generation == clientsGeneration) clientsLoading = false }
        }
    }
    /** The open client card's totals; null until it arrives. */
    var clientCard by mutableStateOf<ClientCardPage?>(null); private set
    fun loadClientCard(id: String): kotlinx.coroutines.Job? {
        val client = api ?: return null
        if (clientCard?.client?.id != id) clientCard = null
        return viewModelScope.launch {
            try { applyClientCard(readCurrent(client, "card:$id") { client.clientCard(id) }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    private fun applyClientCard(page: ClientCardPage) {
        clientCard = page
        val updated = page.client.asClient()
        workspace = workspace?.let { w -> w.copy(clients = w.clients.map { if (it.id == updated.id) updated else it }) }
    }
    /** Saves a client's name, phone and note, then re-reads the card. */
    fun updateClient(id: String, update: ClientUpdate, banner: String, onSaved: () -> Unit = {}) = mutate({ api ->
        api.updateClient(id, update)
        applyClientCard(api.clientCard(id))
    }) { onSaved(); showBanner(banner) }
    /** Sets or removes ([discount] null) the client's "Персональная скидка"; existing bookings keep theirs. */
    fun saveClientDiscount(id: String, discount: ClientDiscount?, onSaved: () -> Unit = {}) = mutate({ api ->
        api.clientDiscount(id, discount)
        applyClientCard(api.clientCard(id))
    }) { onSaved(); showBanner(if (discount == null) "banner.discountRemoved" else "banner.discountSaved") }
    /** A past visit's services at the current catalog's duration and price; services no longer offered keep their own. */
    fun repeatServices(event: Event): List<Service> {
        val catalog = workspace?.master?.profile?.services.orEmpty()
        return event.services.map { old -> catalog.firstOrNull { it.id == old.id } ?: catalog.firstOrNull { it.name == old.name } ?: old }
    }
    fun loadClientVisits(id: String): kotlinx.coroutines.Job? {
        val client = api ?: return null
        return viewModelScope.launch {
            try { applyClientVisits(id, readCurrent(client, "client:$id") { client.clientVisits(id) }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    fun loadHistory(period: String = historyPeriod, filter: String = historyFilter, more: Boolean = false): kotlinx.coroutines.Job? {
        val client = api ?: return null
        if (more && (historyLoading || historyCursor == null)) return null
        val cursor = if (more) historyCursor else null
        val generation = ++historyGeneration
        if (period != historyPeriod || filter != historyFilter) { historyItems = emptyList(); historyCursor = null }
        historyPeriod = period; historyFilter = filter; historyLoading = true
        return viewModelScope.launch {
            try {
                val page = readCurrent(client, "history") { client.history(period, filter, cursor) }
                if (generation == historyGeneration) applyHistory(page, more)
            } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
            finally { if (generation == historyGeneration) historyLoading = false }
        }
    }
    fun loadBookingPage() {
        val client = api ?: return
        viewModelScope.launch {
            try { applyPage(readCurrent(client, "booking-page") { client.bookingPageView() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    fun loadCustomServices() {
        val client = api ?: return
        viewModelScope.launch {
            try { applyServices(readCurrent(client, "custom-services") { client.customServices() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    fun loadClosedDays() {
        val client = api ?: return
        viewModelScope.launch {
            try { applyClosed(readCurrent(client, "closed-days") { client.closedDays() }) }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    private var writes = 0
    private suspend fun reload(api: Api) {
        // A response that lands after the session ended belongs to no one; drop it before it touches state.
        val epoch = sessionEpoch
        suspend fun <T> fresh(request: suspend () -> T): T = request().also { if (epoch != sessionEpoch) throw CancellationException() }
        val home = fresh { api.home() }
        applyHome(home)
        applyMarked(fresh { api.markedDays() }, home.master.id)
        // Other cached days are invalidated and fetched when opened again.
        val visibleDays = setOfNotNull(home.day, activeDay) + changedDays
        loadedDays = loadedDays.intersect(visibleDays)
        for (day in visibleDays) if (day != home.day) applyDay(fresh { api.day(day) })
        if (clientsLoaded) applyClients(fresh { api.clientList() })
        if (historyLoaded) { historyGeneration++; historyLoading = false; applyHistory(fresh { api.history(historyPeriod, historyFilter) }) }
        if (closedLoaded) applyClosed(fresh { api.closedDays() })
        if (pageLoaded) applyPage(fresh { api.bookingPageView() })
        if (servicesLoaded) applyServices(fresh { api.customServices() })
        val generation = pendingGeneration
        val items = fresh { api.bookingRequests() }
        if (generation == pendingGeneration) pendingRequests = items
        changedDays = emptySet()
    }
    private fun applyHome(page: HomePage) {
        val keepRegistrationDraft = workspace?.master?.id == page.master.id &&
            workspace?.master?.profileComplete == false && route == "profile"
        val current = workspace
        val kept = current?.events.orEmpty().filter { event -> dayOf(event.start).toString() != page.day || !replacesOnHome(event) }
        val closed = closedDaysAfter(current?.closedDays.orEmpty(), page.day, page.closed)
        workspace = Workspace(page.master, current?.clients.orEmpty(), (page.events + kept).distinctBy { it.id }, closed, current?.bookingPage, current?.customServices.orEmpty())
        loadedDays = loadedDays + page.day
        if (!page.master.profileComplete) {
            if (!keepRegistrationDraft) { editProfile = page.master.profile; profileStep = 0 }
            route = "profile"
        }
    }
    private fun applyDay(page: DayPage) {
        val current = workspace ?: return
        val kept = current.events.filter { event -> dayOf(event.start).toString() != page.day || event.status == "cancelled" || event.status == "no_show" }
        workspace = current.copy(events = (page.events + kept).distinctBy { it.id }, closedDays = closedDaysAfter(current.closedDays, page.day, page.closed))
        loadedDays = loadedDays + page.day
    }
    private fun applyClients(list: ClientList) {
        workspace = workspace?.copy(clients = list.items)
        list.groups?.let { clientGroups = it }
        clientGroupCounts = list.counts
        clientsLoaded = true
    }
    /** The master's thresholds and the chip counts that came with the client list. */
    var clientGroups by mutableStateOf(ClientGroupSettings.Defaults); private set
    var clientGroupCounts by mutableStateOf<ClientGroupCounts?>(null); private set
    /** "Группы клиентов" in More. */
    var groupsScreen by mutableStateOf(false)
    /** "Акции" in More, and the master's today ("YYYY-MM-DD") they are sorted against. */
    var promotionsScreen by mutableStateOf(false)
    var promotions by mutableStateOf<List<Promotion>>(emptyList()); private set
    var promotionsToday by mutableStateOf(today().toString()); private set
    val activePromotionCount: Int get() = promotions.count { it.status(promotionsToday) == "active" }
    /** Promotions a visit on [day] can use, oldest first (the server's tie order). */
    fun promotionsOn(day: String) = promotions.filter { it.covers(day) }.sortedWith(compareBy({ it.startsOn }, { it.id }))
    fun loadPromotions(): kotlinx.coroutines.Job? {
        val client = api ?: return null
        return viewModelScope.launch {
            try { val page = readCurrent(client, "promotions") { client.promotions() }; promotions = page.items; promotionsToday = page.today }
            catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) }
        }
    }
    /** Creates ([id] null) or edits a promotion; existing bookings keep their discount. */
    fun savePromotion(id: String?, input: PromotionInput, onSaved: () -> Unit) = run { api ->
        val saved = api.savePromotion(id, input)
        promotions = promotions.filterNot { it.id == saved.id } + saved
        onSaved(); showBanner("banner.promotionSaved")
    }
    fun stopPromotion(id: String, onDone: () -> Unit) = run { api ->
        val saved = api.stopPromotion(id)
        promotions = promotions.map { if (it.id == id) saved else it }
        onDone(); showBanner("banner.promotionStopped")
    }
    fun deletePromotion(id: String, onDone: () -> Unit) = run { api ->
        api.deletePromotion(id)
        promotions = promotions.filterNot { it.id == id }
        onDone(); showBanner("banner.promotionDeleted")
    }
    /** Counts for the thresholds, saved or [preview]. */
    suspend fun clientGroupsPage(preview: ClientGroupSettings? = null): ClientGroupsPage {
        val client = api ?: throw ApiFailure(key = "android.serverInvalid")
        val page = readCurrent(client, "client-groups" + (preview?.hashCode() ?: "")) { client.clientGroups(preview) }
        if (preview == null) clientGroups = page.settings
        return page
    }
    /** Saves the thresholds; the client list is re-read so its groups follow. */
    fun saveClientGroups(settings: ClientGroupSettings, onSaved: () -> Unit) = run { api ->
        clientGroups = api.saveClientGroups(settings).settings
        if (clientsLoaded) applyClients(api.clientList())
        onSaved()
        showBanner("banner.settingsSaved")
    }
    private fun applyClientVisits(id: String, items: List<Event>) {
        val current = workspace ?: return
        workspace = current.copy(events = current.events.filter { it.clientId != id || it.kind != "booking" } + items)
    }
    private fun applyHistory(page: HistoryPage, more: Boolean = false) {
        historyItems = if (more) (historyItems + page.items).distinctBy { it.id } else page.items
        historyCursor = page.nextCursor
        historyStats = page.stats
        val current = workspace ?: return
        workspace = current.copy(events = current.events.filter { old -> page.items.none { it.id == old.id } } + page.items)
        monthDone = page.monthDone
        historyLoaded = true
    }
    private fun applyPage(page: BookingPageView) {
        workspace = workspace?.copy(bookingPage = page.bookingPage)
        monthDone = page.monthDone
        pageLoaded = true
    }
    private fun applyServices(items: List<CustomService>) {
        workspace = workspace?.copy(customServices = items)
        servicesLoaded = true
    }
    private fun applyClosed(days: List<String>) {
        workspace = workspace?.copy(closedDays = days)
        closedLoaded = true
    }
    private fun applyMarked(days: List<String>, masterId: String) {
        markedDays = days.toSet()
        prefs.edit().putString(markedKey(masterId), days.joinToString(",")).apply()
    }
    private fun cachedMarkedDays(masterId: String) =
        prefs.getString(markedKey(masterId), null)?.split(',')?.filter { it.isNotBlank() }?.toSet() ?: emptySet()
    private fun markedKey(masterId: String) = "markedDays:$masterId"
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
        notifications = emptyList(); notificationCursor = null; unreadNotificationCount = 0; pendingRequestCount = 0; pendingRequests = emptyList(); notificationsLoaded = false; loadedNotificationFilter = null; notificationGeneration++
        workspace?.master?.id?.let { prefs.edit().remove(markedKey(it)).apply() }
        clearLoadedData()
        signedIn = false; workspace = null; route = "main"; tab = 0; editProfile = Profile(); booking = BookingDraft(); selectedClient = null
    }
    private fun clearLoadedData() {
        sessionEpoch++
        clientsGeneration++
        readGenerations.clear()
        dayJob?.cancel()
        markedDays = emptySet(); monthDone = 0; clientsLoaded = false; clientsLoading = false; clientGroups = ClientGroupSettings.Defaults; clientGroupCounts = null; groupsScreen = false
        promotionsScreen = false; promotions = emptyList()
        loadedDays = emptySet(); dayLoadFailed = null; activeDay = null; changedDays = emptySet()
        pendingAddressChange = null
        historyGeneration++; historyItems = emptyList(); historyCursor = null; historyLoading = false; historyStats = HistoryStats(); historyLoaded = false; closedLoaded = false; pageLoaded = false; servicesLoaded = false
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
        val epoch = sessionEpoch
        run { api ->
            val keepEditor = addressSaveStaysInEditor
            val before = workspace?.master?.profile
            val editsHours = profileStep == 3
            try {
                val draft = pendingAddressChange?.first ?: editProfile
                val preview = api.previewProfile(draft)
                // A save that outlives its session must not leave a confirmation for the next account.
                if (epoch != sessionEpoch) throw CancellationException()
                if (preview.affected.isNotEmpty() && confirmationToken != preview.token) {
                    pendingAddressChange = draft to preview
                    return@run
                }
                val result = api.profile(draft, confirmationToken)
                if (epoch != sessionEpoch) throw CancellationException()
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
                if (keepEditor && epoch == sessionEpoch) { editProfile = workspace!!.master.profile; pendingAddressChange = null }
                throw error
            }
        }
    }
    /** Settings service changes persist immediately without leaving the list. */
    /** Marks a finished visit as a no-show, or restores it as completed. */
    fun setNoShow(id: String, noShow: Boolean, onDone: () -> Unit = {}) = mutate({ it.attendance(id, noShow) }, onDone)
    /** Saves the master's note on one visit; lists show it right away, without a reload. */
    fun saveBookingNote(id: String, note: String, onSaved: () -> Unit = {}) = run { api ->
        val text = note.trim()
        api.bookingNote(id, text)
        workspace = workspace?.let { w -> w.copy(events = w.events.map { if (it.id == id) it.copy(note = text) else it }) }
        historyItems = historyItems.map { if (it.id == id) it.copy(note = text) else it }
        onSaved()
    }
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
    fun openBooking(client: Client? = null, day: String = today().toString(), start: String? = null, services: List<Service> = emptyList()) {
        booking = BookingDraft(client = client, day = day, start = start, services = services); route = "booking"
    }
}

private fun replacesOnHome(event: Event) = event.status == "scheduled" && (event.kind == "booking" || event.kind == "break")
private fun closedDaysAfter(days: List<String>, day: String, closed: Boolean) = days.filter { it != day } + if (closed) listOf(day) else emptyList()
private fun isHistoryEvent(event: Event): Boolean {
    if (event.kind != "booking") return false
    val now = java.time.Instant.now()
    return when (event.status) {
        "cancelled" -> instant(event.start) <= now
        "scheduled", "no_show" -> instant(event.end) <= now
        else -> false
    }
}

data class BookingDraft(
    val client: Client? = null, val newClient: Client = Client(), val isNew: Boolean = false,
    val services: List<Service> = emptyList(), val day: String = today().toString(), val start: String? = null,
    val note: String = "", val remindClient: Boolean = false,
    /** "Перерыв после услуги": minutes kept free after the visit. */
    val bufferMinutes: Int = 0,
    /** The master's choice for this visit; until made, the client's own discount applies. */
    val discountChoice: VisitDiscount? = null, val discountTouched: Boolean = false,
) {
    /** Until the master picks one, the best of the client's discount and the promotions on the visit day. */
    fun discountFor(client: Client?, promotions: List<Promotion>): VisitDiscount? {
        // A promotion the master picked stops being valid when the day leaves its period: back to the best one.
        val stale = discountChoice?.promotion?.let { picked -> promotions.none { it.id == picked.id } } == true
        return if (discountTouched && !stale) discountChoice else VisitDiscount.best(client?.discount, promotions, services.sumOf { it.priceMinor })
    }
}
