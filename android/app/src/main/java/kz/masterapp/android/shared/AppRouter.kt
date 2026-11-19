package kz.masterapp.android.shared

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kz.masterapp.android.features.subscription.PremiumPeriod

/**
 * Where the master is in the app: the tab, the root route and the More sub-screens. Plain state the
 * screens read and the session host resets on sign-out. Routes are strings: "main", "profile",
 * "welcome", "booking", "client" and "intro" (the intro slides again, from More).
 */
class AppRouter {
    var tab by mutableIntStateOf(0)
    var route by mutableStateOf("main")
    /** The client whose card is open. */
    var selectedClient by mutableStateOf<String?>(null)
    /** The client groups screen in More. */
    var groupsScreen by mutableStateOf(false)
    /** The promotions screen in More. */
    var promotionsScreen by mutableStateOf(false)
    /** The expenses screen in More. */
    var expensesScreen by mutableStateOf(false)
    /** The month the expenses screen opens on when the report opened it; null means the current month. */
    var expensesMonth by mutableStateOf<String?>(null)
    /** The report screen in More. */
    var reportScreen by mutableStateOf(false)
    /** A filter the Clients tab applies when it next shows, set by another screen. */
    var clientsFilter by mutableStateOf<String?>(null)
    /** Opens More → Appointment history. */
    var historyScreen by mutableStateOf(false)
    /** Opens More → Appointment settings, including from share/QR when booking is off. */
    var bookingSettingsScreen by mutableStateOf(false)
    /** Opens More → Notifications: which events push to the phone. */
    var notificationSettingsScreen by mutableStateOf(false)
    /** Opens More → "Message me" button in the clients' WhatsApp reminders. */
    var clientContactScreen by mutableStateOf(false)
    var showBookingQr by mutableStateOf(false)
    /** More → Subscription. */
    var subscriptionScreen by mutableStateOf(false)
    /** The Premium paywall over the whole app; null when closed. */
    var paywall by mutableStateOf<PaywallRoute?>(null)

    /** A tab-bar tap: any tab but More closes the More sub-screens, and every tap returns to the main route. */
    fun selectTab(index: Int) {
        if (index != 4) { bookingSettingsScreen = false; notificationSettingsScreen = false; clientContactScreen = false; historyScreen = false; groupsScreen = false; promotionsScreen = false; expensesScreen = false; reportScreen = false; subscriptionScreen = false; expensesMonth = null }
        route = "main"
        tab = index
    }

    fun openClient(id: String) { selectedClient = id; route = "client" }

    fun closeClient() { route = "main" }

    /** The group rule's "edit" on the Clients tab opens the group settings in More. */
    fun openGroupsFromClients() { tab = 4; groupsScreen = true }

    /** The report's "haven't visited lately": the Clients tab, filtered to that group. */
    fun showLapsedClients() { clientsFilter = "lapsed"; selectTab(2) }

    /** Opens the paywall on [period]. */
    fun openPaywall(period: PremiumPeriod = PremiumPeriod.Year, opensReport: Boolean = false, showsSubscription: Boolean = true) {
        paywall = PaywallRoute(period, opensReport, showsSubscription)
    }

    /** The success screen's "View subscription": the paywall closes onto More → Subscription. */
    fun showSubscription() { paywall = null; tab = 4; route = "main"; subscriptionScreen = true }

    fun openBookingSettings() { tab = 4; route = "main"; bookingSettingsScreen = true }

    /** The draft is already in the New appointment store. */
    fun openBooking() { route = "booking" }

    fun closeToMain() { route = "main" }

    /** More → "App tour": the intro slides over the whole app; they close back to More. */
    fun openAppTour() { route = "intro" }

    /**
     * The session ended. A successful sign-out ([loggedOut]) also closes the open screens and returns to the
     * first tab; a 401 leaves them as they were.
     */
    fun reset(loggedOut: Boolean) {
        groupsScreen = false; promotionsScreen = false; expensesScreen = false; reportScreen = false; expensesMonth = null; clientsFilter = null
        notificationSettingsScreen = false; clientContactScreen = false; subscriptionScreen = false; paywall = null
        route = "main"
        if (loggedOut) { showBookingQr = false; bookingSettingsScreen = false; historyScreen = false; tab = 0; selectedClient = null }
    }
}

/**
 * How the paywall was opened: the plan it starts on, [opensReport] when the locked report opened it (its success
 * screen leads back to the report), and [showsSubscription] unless the Subscription screen is already under it.
 */
data class PaywallRoute(val period: PremiumPeriod = PremiumPeriod.Year, val opensReport: Boolean = false, val showsSubscription: Boolean = true)
