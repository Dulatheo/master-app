package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kz.masterapp.android.Banner
import kz.masterapp.core.*
import java.time.Instant

/** The stores a session resets on sign-out and feeds on every Home answer. */
class SessionStores(
    val clients: ClientsStore,
    val promotions: PromotionsStore,
    val bookings: BookingsStore,
    val history: HistoryStore,
    val bookingSettings: BookingSettingsStore,
    val bookingRequests: BookingRequestsStore,
    val schedule: ScheduleStore,
    val newAppointment: NewAppointmentStore,
    val subscription: SubscriptionStore,
)

/**
 * What the session needs from the navigation and registration state it does not own. `AppSessionHost`
 * implements it over the router, the registration flow and the profile store.
 */
interface SessionHost {
    val tab: Int
    val route: String
    val historyScreen: Boolean
    val selectedClient: String?
    /** A Home answer was applied; [previous] is the workspace it replaced. Opens registration for an incomplete profile. */
    fun sessionDidLoadHome(page: HomePage, previous: Workspace?)
    /**
     * The session ended. [loggedOut] is true after a successful sign-out, which also closes the open screens and
     * returns to the first tab; a 401 ([loggedOut] false) keeps the tab, the selected client and those screens.
     */
    fun sessionDidEnd(loggedOut: Boolean)
}

/**
 * The signed-in session: sign-in, restore, the workspace reads, sign-out, and the request rules every store goes
 * through (see [RequestCoordinator]). The stores are attached after they are built, because they take the session
 * as their coordinator.
 */
class AuthSession(
    storage: SessionStore,
    val server: String,
    override val scope: CoroutineScope,
    private val debug: Boolean,
    private val haptic: () -> Unit,
) : RequestCoordinator {
    var api: Api? = null; private set
    var workspace by mutableStateOf<Workspace?>(null); private set
    var signedIn by mutableStateOf(false); private set
    var refreshing by mutableStateOf(false); private set
    override var busy by mutableStateOf(false); private set
    var error by mutableStateOf<ApiFailure?>(null)
    var notice by mutableStateOf<String?>(null)
    /** Success banner at the top of the screen; see SuccessBanner.kt. */
    var banner by mutableStateOf<Banner?>(null)
    var challenge by mutableStateOf<Challenge?>(null); private set
    var phone by mutableStateOf(""); private set
    var retryAt by mutableStateOf(Instant.EPOCH); private set

    private lateinit var stores: SessionStores
    private lateinit var host: SessionHost
    private var sessionEpoch = 0
    private val readGenerations = mutableMapOf<String, Int>()
    private var writes = 0

    /** Changes whenever the data of a session is dropped. */
    internal val epoch: Int get() = sessionEpoch

    init { connect(storage) }

    /** Called once by `AppDependencies`, after the stores are built on top of this session. */
    fun attach(stores: SessionStores, host: SessionHost) { this.stores = stores; this.host = host }

    private fun connect(storage: SessionStore) {
        try {
            api = Api(server, debug, storage, debugLog = if (debug) ({ message ->
                message.chunked(3000).forEach { android.util.Log.d("MasterAppAPI", it) }
            }) else null)
            signedIn = api?.session != null
        }
        catch (e: ApiFailure) { error = e; api = null; signedIn = false }
    }

    fun showBanner(key: String, subtitle: String? = null, dark: Boolean = false, action: (() -> Unit)? = null, args: List<Any> = emptyList()) {
        banner = Banner(System.nanoTime(), key, subtitle, dark, action, args)
        haptic()
    }
    override fun showBanner(key: String) { showBanner(key, null, false, null, emptyList()) }
    override fun showBanner(key: String, args: List<Any>) { showBanner(key, null, false, null, args) }
    override fun showBanner(key: String, subtitle: String?, dark: Boolean, action: (() -> Unit)?) { showBanner(key, subtitle, dark, action, emptyList()) }

    override suspend fun <T> read(key: String, request: suspend () -> T): T = readCurrent(api ?: throw CancellationException(), key, request)
    override fun save(action: suspend () -> Unit) = perform { action() }
    override fun write(action: suspend () -> Unit, onSuccess: () -> Unit) = mutate({ action() }, onSuccess)
    override suspend fun reload() { reloadAfterSave(api ?: throw CancellationException()) }
    override fun report(error: Throwable) = fail(error)
    override fun showNotice(key: String) { notice = key }

    fun fail(t: Throwable) {
        error = t as? ApiFailure ?: ApiFailure(key = "backend.requestFailed")
        if (api?.session == null && signedIn) {
            clearLoadedData(); signedIn = false; workspace = null; stores.newAppointment.reset()
            host.sessionDidEnd(loggedOut = false)
        }
    }

    /** Runs one save with the UI held busy. Ignored while another save runs. */
    internal fun perform(block: suspend (Api) -> Unit) {
        if (busy) return
        val client = api ?: kotlin.run { error = ApiFailure(key = "android.serverInvalid"); return }
        busy = true
        writes++
        scope.launch { try { block(client) } catch (e: CancellationException) { throw e } catch (e: Exception) { fail(e) } finally { writes++; busy = false } }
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
        client.session?.masterId?.let { stores.schedule.showCachedMarks(it) }
        scope.launch {
            try {
                val incoming = try { readCurrent(client, "home") { client.home() } } catch (e: ApiFailure) {
                    if (e.status != 0 || e.key != "backend.connection") throw e
                    kotlinx.coroutines.delay(1500)
                    readCurrent(client, "home") { client.home() }
                }
                // A write that started meanwhile reloads on its own; this snapshot may predate it.
                if (epoch == sessionEpoch) {
                    applyHome(incoming)
                    stores.schedule.applyMarked(readCurrent(client, "marked-days") { client.markedDays() }, incoming.master.id)
                    when {
                        host.historyScreen -> stores.history.load()?.join()
                        host.route == "client" -> { stores.clients.load()?.join(); host.selectedClient?.let { stores.bookings.loadClientVisits(it)?.join() } }
                        host.tab == 2 -> stores.clients.load()?.join()
                        else -> (day ?: if (host.tab == 1) stores.schedule.scheduleDay else stores.schedule.activeDay)?.let {
                            if (it != incoming.day) stores.schedule.ensureDay(it)?.join()
                        }
                    }
                    stores.bookingRequests.load()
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

    /** Re-reads Home and every screen that was loaded, after a save. Runs inside [perform]. */
    internal suspend fun reloadAfterSave(api: Api) {
        // A response that lands after the session ended belongs to no one; drop it before it touches state.
        val epoch = sessionEpoch
        suspend fun <T> fresh(request: suspend () -> T): T = request().also { if (epoch != sessionEpoch) throw CancellationException() }
        val home = fresh { api.home() }
        applyHome(home)
        stores.schedule.applyMarked(fresh { api.markedDays() }, home.master.id)
        // Other cached days are invalidated and fetched when opened again.
        for (day in stores.schedule.beginSaveRefresh(home.day)) stores.schedule.applyDay(fresh { stores.schedule.dayDuringSave(day) })
        if (stores.clients.loaded) stores.clients.apply(fresh { stores.clients.rosterDuringSave() })
        if (stores.history.loaded) { stores.history.beginRefresh(); stores.history.apply(fresh { stores.history.firstPageDuringSave() }) }
        if (stores.schedule.closedLoaded) stores.schedule.applyClosed(fresh { stores.schedule.closedDaysDuringSave() })
        if (stores.bookingSettings.pageLoaded) stores.bookingSettings.applyPage(fresh { stores.bookingSettings.pageDuringSave() })
        if (stores.bookingSettings.servicesLoaded) stores.bookingSettings.applyServices(fresh { stores.bookingSettings.customServicesDuringSave() })
        val generation = stores.bookingRequests.beginRefresh()
        stores.bookingRequests.apply(fresh { stores.bookingRequests.requestsDuringSave() }, generation)
        stores.schedule.finishSaveRefresh()
    }

    private fun applyHome(page: HomePage) {
        val previous = workspace
        workspace = Workspace(page.master, previous?.clients.orEmpty())
        stores.schedule.applyHome(page)
        host.sessionDidLoadHome(page, previous)
    }

    /** Replaces the master in the workspace, e.g. with the profile the server accepted. */
    internal fun updateMaster(transform: (Master) -> Master) {
        workspace = workspace?.let { it.copy(master = transform(it.master)) }
    }

    fun requestCode(value: String) {
        val normalized = normalizePhone(value) ?: kotlin.run { error = ApiFailure(key = "addClient.phoneRequired"); return }
        perform { api -> val next = api.requestCode(normalized); phone = normalized; challenge = next; retryAt = Instant.now().plusSeconds(next.retryAfterSeconds.toLong()) }
    }
    fun resetChallenge() { challenge = null }
    fun verify(code: String) = perform { api ->
        val current = challenge ?: throw ApiFailure(key = "backend.requestCodeAgain")
        api.verify(current.challengeId, code); signedIn = true; challenge = null; reloadAfterSave(api)
    }
    fun logout() = perform { api ->
        api.logout()
        endLocally()
    }
    /**
     * The account is deleted: the server already ended the session, so only the local state goes, as after
     * [logout] but without `DELETE auth/session`. Runs inside a save, after `Api.deleteAccount` cleared the token.
     */
    fun endAfterAccountDeletion() = endLocally()
    private fun endLocally() {
        stores.bookingRequests.reset()
        workspace?.master?.id?.let { stores.schedule.forgetMarks(it) }
        clearLoadedData()
        signedIn = false; workspace = null; stores.newAppointment.reset()
        host.sessionDidEnd(loggedOut = true)
    }
    private fun clearLoadedData() {
        sessionEpoch++
        stores.clients.reset()
        readGenerations.clear()
        stores.schedule.reset()
        stores.promotions.reset()
        stores.history.reset()
        stores.bookings.reset()
        stores.bookingSettings.reset()
        stores.subscription.reset()
    }

    /** Report a committed mutation separately from a failed subsequent refresh. */
    fun mutate(action: suspend (Api) -> Unit, onSuccess: () -> Unit = {}) = perform { api ->
        action(api); onSuccess()
        try { reloadAfterSave(api) } catch (e: CancellationException) { throw e } catch (e: Exception) {
            if (e is ApiFailure && e.status == 401) fail(e) else notice = "backend.savedRefreshFailed"
        }
    }
}
