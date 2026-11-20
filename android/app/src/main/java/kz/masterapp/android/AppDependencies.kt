package kz.masterapp.android

import kz.masterapp.android.features.clientcontact.ApiClientContactRepository
import kz.masterapp.android.features.clientcontact.ClientContactStore
import kz.masterapp.android.features.clientcontact.ApiReminderSettingsRepository
import kz.masterapp.android.features.clientcontact.ReminderSettingsStore
import android.app.Application
import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kz.masterapp.android.features.account.ApiAccountDeletionRepository
import kz.masterapp.android.features.appupdate.ApiAppUpdateRepository
import kz.masterapp.android.features.appupdate.AppUpdateViewModel
import kz.masterapp.android.features.support.ApiSupportRepository
import kz.masterapp.android.features.bookings.ApiBookingsRepository
import kz.masterapp.android.features.bookingsettings.ApiBookingSettingsRepository
import kz.masterapp.android.features.clients.ApiClientsRepository
import kz.masterapp.android.features.history.ApiHistoryRepository
import kz.masterapp.android.features.newappointment.ApiNewAppointmentRepository
import kz.masterapp.android.features.notifications.ApiNotificationsRepository
import kz.masterapp.android.features.notifications.ApiPushRepository
import kz.masterapp.android.features.notifications.PushCenter
import kz.masterapp.android.features.notifications.PushPlatform
import kz.masterapp.android.push.AndroidPushPlatform
import kz.masterapp.android.features.expenses.ApiExpensesRepository
import kz.masterapp.android.features.reports.ApiReportsRepository
import kz.masterapp.android.features.promotions.ApiPromotionsRepository
import kz.masterapp.android.features.registration.ApiProfileRepository
import kz.masterapp.android.features.registration.RegistrationFlow
import kz.masterapp.android.features.schedule.ApiScheduleRepository
import kz.masterapp.android.features.subscription.ApiSubscriptionRepository
import kz.masterapp.android.features.subscription.PlayPremiumCatalog
import kz.masterapp.android.features.subscription.PremiumCatalog
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.AuthSession
import kz.masterapp.android.shared.BookingRequestsStore
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.BreaksStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.android.shared.MarkedDaysCache
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.android.shared.SessionHost
import kz.masterapp.android.shared.SessionStores
import kz.masterapp.android.shared.SubscriptionStore
import kz.masterapp.core.*

/**
 * Creates the session, the stores, the router and the registration flow once, in dependency order, and attaches
 * the stores and the host to the session. The ViewModel factories take their stores and the coordinator from
 * here. [scope] runs the session's coroutines. [host] is `AppSessionHost` unless a test passes its own. [catalog] is
 * Google Play Billing unless a test passes its own store.
 */
class AppDependencies(
    app: Application,
    storage: SessionStore,
    endpoint: String,
    scope: CoroutineScope,
    host: SessionHost? = null,
    pushPlatform: PushPlatform = AndroidPushPlatform(app),
    catalog: PremiumCatalog = PlayPremiumCatalog(app),
) {
    private val preferences = app.getSharedPreferences("preferences", Context.MODE_PRIVATE)
    val session = AuthSession(storage, endpoint, scope, BuildConfig.DEBUG) { successHaptic(app) }
    /** The profile the stores read their working hours and defaults from. */
    val profile: () -> Profile? = { session.workspace?.master?.profile }

    private val startupScope = scope
    private val api: Api? get() = session.api
    /** The update gate: shown over everything, checked alongside the session so startup does not wait for it. */
    val updates = AppUpdateViewModel(api?.let(::ApiAppUpdateRepository), preferences, canonicalAppVersion(BuildConfig.VERSION_NAME), "appUpdate:${api?.baseUrl}")
    // [bookings], [history] and [bookingSettings] refer to each other. Their callbacks are lambdas that read the
    // property when they run, never bound references like `history::noteSaved`.
    val clients = ClientsStore(session, api?.let(::ApiClientsRepository))
    val promotions = PromotionsStore(session, api?.let(::ApiPromotionsRepository))
    val bookings: BookingsStore = BookingsStore(session, api?.let(::ApiBookingsRepository)) { id, text -> history.noteSaved(id, text) }
    val history: HistoryStore = HistoryStore(session, api?.let(::ApiHistoryRepository)) { page -> bookings.applyHistory(page) }
    val bookingSettings: BookingSettingsStore = BookingSettingsStore(session, api?.let(::ApiBookingSettingsRepository)) { bookings.setMonthDone(it) }
    val bookingRequests = BookingRequestsStore(session, api?.let(::ApiNotificationsRepository))
    val schedule = ScheduleStore(session, api?.let(::ApiScheduleRepository), bookings, profile, PreferencesMarkedDays(preferences))
    val breaks = BreaksStore(session, api?.let(::ApiScheduleRepository), bookings)
    val newAppointment = NewAppointmentStore(session, api?.let(::ApiNewAppointmentRepository), profile)
    /** Jazu Premium: the server's plan, and the store's prices and purchases. A purchase is tied to the signed-in master. */
    val subscription = SubscriptionStore(session, api?.let(::ApiSubscriptionRepository), catalog) { session.api?.session?.masterId }
    /** Only the Expenses screen reads expenses, so there is no store: its ViewModel works over this. */
    val expensesRepository = api?.let(::ApiExpensesRepository)
    /** Only the Report screen reads the report, so there is no store either. */
    val reportsRepository = api?.let(::ApiReportsRepository)
    /** Account deletion has no store either: its ViewModel keeps the code step. */
    val accountDeletionRepository = api?.let(::ApiAccountDeletionRepository)
    val supportRepository = api?.let(::ApiSupportRepository)

    val router = AppRouter()
    /** Push on this phone: the token, the toggles, taps and Home's "notifications are off" banner. */
    val clientContact = ClientContactStore(session, api?.let(::ApiClientContactRepository))
    val reminderSettings = ReminderSettingsStore(session, api?.let(::ApiReminderSettingsRepository))
    val push = PushCenter(session, api?.let(::ApiPushRepository), router, bookings, history, preferences, pushPlatform)
    val registration = RegistrationFlow(preferences)
    val language = AppLanguage(preferences)
    /** The profile draft and its saves; named so it does not collide with the [profile] lambda. */
    val profileStore = ProfileStore(session, api?.let(::ApiProfileRepository), profile, session::updateMaster, { uri -> preparePhoto(app, uri) }, { session.error = it })

    init {
        session.attach(SessionStores(clients, promotions, bookings, history, bookingSettings, bookingRequests, schedule, newAppointment, subscription),
            host ?: AppSessionHost(router, registration, profileStore, push))
    }

    /**
     * Opens the app: a master who was already signed in before the intro existed skips it, and the workspace is
     * read. Runs after everything is wired, since the first answer reaches the host.
     */
    fun start() {
        startupScope.launch { updates.check() }
        if (session.signedIn) {
            if (!registration.introSeen) registration.finishIntro()
            session.refresh()
        }
    }
}

/** The calendar dots in the app's preferences, one entry per master. */
private class PreferencesMarkedDays(private val prefs: android.content.SharedPreferences) : MarkedDaysCache {
    private fun key(masterId: String) = "markedDays:$masterId"
    override fun read(masterId: String): Set<String> =
        prefs.getString(key(masterId), null)?.split(',')?.filter { it.isNotBlank() }?.toSet() ?: emptySet()
    override fun write(masterId: String, days: List<String>) { prefs.edit().putString(key(masterId), days.joinToString(",")).apply() }
    override fun delete(masterId: String) { prefs.edit().remove(key(masterId)).apply() }
}
