package kz.masterapp.android

import android.app.Application
import android.content.Context
import androidx.compose.runtime.*
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.CancellationException
import kz.masterapp.android.shared.*
import kz.masterapp.core.*

class AppState @JvmOverloads constructor(
    app: Application,
    storage: SessionStore = SecureSessions(app),
    endpoint: String = BuildConfig.API_URL,
) : AndroidViewModel(app), SessionHost {
    private val prefs = app.getSharedPreferences("preferences", Context.MODE_PRIVATE)
    /** The session and the stores; the ViewModel factories take their dependencies from here. */
    val dependencies = AppDependencies(app, storage, endpoint, viewModelScope, this)
    val session: AuthSession = dependencies.session
    var language by mutableStateOf(prefs.getString("language", "ru")!!); private set
    /** Intro slides run once per install, before the first phone entry. */
    var introSeen by mutableStateOf(prefs.getBoolean("introSeen", false)); private set
    // TODO(arch): module 8b - callers read the session and dependencies directly; these forwarders go away.
    val api: Api? get() = session.api
    val server: String get() = session.server
    val workspace: Workspace? get() = session.workspace
    val signedIn: Boolean get() = session.signedIn
    val refreshing: Boolean get() = session.refreshing
    val busy: Boolean get() = session.busy
    val challenge: Challenge? get() = session.challenge
    val phone: String get() = session.phone
    val retryAt: java.time.Instant get() = session.retryAt
    var error: ApiFailure?
        get() = session.error
        set(value) { session.error = value }
    var notice: String?
        get() = session.notice
        set(value) { session.notice = value }
    var banner: Banner?
        get() = session.banner
        set(value) { session.banner = value }
    val clients: ClientsStore get() = dependencies.clients
    val promotions: PromotionsStore get() = dependencies.promotions
    val bookings: BookingsStore get() = dependencies.bookings
    val history: HistoryStore get() = dependencies.history
    val bookingSettings: BookingSettingsStore get() = dependencies.bookingSettings
    val bookingRequests: BookingRequestsStore get() = dependencies.bookingRequests
    val schedule: ScheduleStore get() = dependencies.schedule
    val breaks: BreaksStore get() = dependencies.breaks
    val newAppointment: NewAppointmentStore get() = dependencies.newAppointment
    fun showBanner(key: String, subtitle: String? = null, dark: Boolean = false, action: (() -> Unit)? = null, args: List<Any> = emptyList()) =
        session.showBanner(key, subtitle, dark, action, args)
    fun refresh(day: String? = null) = session.refresh(day)
    fun fail(t: Throwable) = session.fail(t)
    fun mutate(action: suspend (Api) -> Unit, onSuccess: () -> Unit = {}) = session.mutate(action, onSuccess)
    fun requestCode(value: String) = session.requestCode(value)
    fun resetChallenge() = session.resetChallenge()
    fun verify(code: String) = session.verify(code)
    fun logout() = session.logout()
    var showBookingQr by mutableStateOf(false)
    // TODO(arch): module 8b - navigation and the registration draft move to the router and the registration flow.
    override var tab by mutableIntStateOf(0)
    override var route by mutableStateOf("main")
    var editProfile by mutableStateOf(Profile())
    var profileStep by mutableIntStateOf(0)
    var photoProcessing by mutableStateOf(false); private set
    override var selectedClient by mutableStateOf<String?>(null)
    /** "Группы клиентов" in More. */
    var groupsScreen by mutableStateOf(false)
    /** "Акции" in More. */
    var promotionsScreen by mutableStateOf(false)
    /** Opens More → Appointment history. */
    override var historyScreen by mutableStateOf(false)
    /** Opens More → Appointment settings, including from share/QR when booking is off. */
    var bookingSettingsScreen by mutableStateOf(false)
    /** The first save finishes registration and shows the "all set" screen; later saves are profile edits. */
    var pendingAddressChange by mutableStateOf<Pair<Profile, AddressPreview>?>(null)
    private var addressSaveStaysInEditor = false
    // Installs that were already signed in before the intro existed skip it. Last, so every property above exists.
    init { if (session.signedIn) { if (!introSeen) finishIntro(); session.refresh() } }
    fun finishIntro() { introSeen = true; prefs.edit().putBoolean("introSeen", true).apply() }
    fun chooseLanguage(value: String) { language = value; prefs.edit().putString("language", value).apply() }

    override fun sessionDidLoadHome(page: HomePage, previous: Workspace?) {
        val keepRegistrationDraft = previous?.master?.id == page.master.id &&
            previous?.master?.profileComplete == false && route == "profile"
        if (!page.master.profileComplete) {
            if (!keepRegistrationDraft) { editProfile = page.master.profile; profileStep = 0 }
            route = "profile"
        }
    }
    override fun sessionDidEnd(loggedOut: Boolean) {
        groupsScreen = false; promotionsScreen = false; pendingAddressChange = null
        route = "main"; editProfile = Profile()
        // A successful sign-out also closes the open screens; a 401 leaves them as they were.
        if (loggedOut) { showBookingQr = false; bookingSettingsScreen = false; historyScreen = false; tab = 0; selectedClient = null }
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
            catch (e: Exception) { session.error = ApiFailure(key = "backend.photoInvalid") }
            finally { photoProcessing = false }
        }
    }
    fun saveProfile(confirmationToken: String? = null, stayInEditor: Boolean = false) {
        if (busy) return
        if (pendingAddressChange == null) addressSaveStaysInEditor = stayInEditor
        val finishesRegistration = workspace?.master?.profileComplete == false
        val epoch = session.epoch
        session.perform { api ->
            val keepEditor = addressSaveStaysInEditor
            val before = workspace?.master?.profile
            val editsHours = profileStep == 3
            try {
                val draft = pendingAddressChange?.first ?: editProfile
                val preview = api.previewProfile(draft)
                // A save that outlives its session must not leave a confirmation for the next account.
                if (epoch != session.epoch) throw CancellationException()
                if (preview.affected.isNotEmpty() && confirmationToken != preview.token) {
                    pendingAddressChange = draft to preview
                    return@perform
                }
                val result = api.profile(draft, confirmationToken)
                if (epoch != session.epoch) throw CancellationException()
                session.updateMaster { it.copy(profile = result.profile, profileComplete = true) }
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
                    if (bannerKey != null) session.showBanner(bannerKey) else session.notice = "android.saved"
                }
                session.reloadAfterSave(api)
            } catch (error: Exception) {
                if (keepEditor && epoch == session.epoch) { editProfile = workspace!!.master.profile; pendingAddressChange = null }
                throw error
            }
        }
    }
    /** Settings service changes persist immediately without leaving the list. */
    /** [onSaved] runs after the server accepted the list (e.g. to select a new service in a booking). */
    fun saveServices(services: List<Service>, onSaved: () -> Unit = {}) = session.perform { api ->
        val current = workspace?.master?.profile ?: return@perform
        val result = api.profile(current.copy(services = services))
        session.updateMaster { it.copy(profile = result.profile) }
        editProfile = result.profile
        session.showBanner(listChangeKey(current.services, services, { it.id }, "service"))
        onSaved()
    }
    // TODO(arch): module 8b - navigation moves to the router; the draft itself is in [newAppointment].
    fun openBooking(client: Client? = null, day: String = today().toString(), start: String? = null, services: List<Service> = emptyList()) {
        newAppointment.open(client, day, start, services); route = "booking"
    }
}
