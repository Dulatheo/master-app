package kz.masterapp.android

import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.List
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.viewmodel.compose.viewModel
import kotlinx.coroutines.delay
import kz.masterapp.android.features.clients.ClientDetail
import kz.masterapp.android.features.clients.ClientsScreen
import kz.masterapp.android.features.newappointment.BookingScreen
import kz.masterapp.android.features.notifications.NotificationsScreen
import kz.masterapp.android.features.schedule.ScheduleScreen
import kz.masterapp.android.features.schedule.TimelineCreateOverlay
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { val state: AppState = viewModel(); App(state) }
    }
}
/** [splash] shows the static launch icon during the initial load (off in screen tests). */
@Composable fun App(state: AppState, splash: Boolean = true) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val translations = remember { Translations(context) }
    val lang = state.language
    CompositionLocalProvider(LocalLanguage provides lang, LocalStrings provides { key, args -> translations.text(lang, key, *args) }) {
        MasterTheme {
            val owner = LocalLifecycleOwner.current
            DisposableEffect(owner, state) {
                val observer = LifecycleEventObserver { _, event -> if (event == Lifecycle.Event.ON_RESUME && state.signedIn && state.workspace != null) state.refresh() }
                owner.lifecycle.addObserver(observer)
                onDispose { owner.lifecycle.removeObserver(observer) }
            }
            Surface(Modifier.fillMaxSize(), color = Soft) {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).imePadding()) {
                    if (state.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    when {
                        !state.signedIn -> if (state.introSeen) AuthScreen(state) else OnboardingScreen(state)
                        state.workspace == null -> Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                            Title("Tolyq"); Text(s(if (state.busy) "backend.loading" else "android.retryLoad"))
                            Action(s("backend.retry"), !state.busy) { state.refresh() }
                            TextButton({ state.logout() }, enabled = !state.busy) { Text(s("more.logOut")) }
                        }
                        state.workspace?.master?.profileComplete == false || state.route == "profile" -> ProfileScreen(state)
                        state.route == "welcome" -> RegistrationDoneScreen(state)
                        state.route == "booking" -> BookingScreen(state)
                        else -> MainShell(state)
                    }
                }
                // Above the tab bar: the timeline's quick-create sheet and its dim.
                TimelineCreateOverlay(state)
                if (state.showBookingQr) BookingQr(state)
                AddressChangeReview(state)
                if (state.error != null) {
                    val error = state.error!!
                    AlertDialog(onDismissRequest = { state.error = null }, title = { Text(s("backend.errorTitle")) },
                        text = { Text(s(error.key) + (error.detail?.let { "\n\n$it" } ?: "")) },
                        confirmButton = { TextButton({ state.error = null }) { Text(s("newAppointment.ok")) } })
                }
                if (state.notice != null) AlertDialog(onDismissRequest = { state.notice = null }, text = { Text(s(state.notice!!)) },
                    confirmButton = { TextButton({ state.notice = null }) { Text(s("newAppointment.ok")) } })
                SuccessBannerHost(state)
                var splashVisible by rememberSaveable { mutableStateOf(splash) }
                if (splashVisible) {
                    SplashScreen(loading = state.signedIn && state.workspace == null && state.error == null) { splashVisible = false }
                }
            }
        }
    }
}
@Composable fun MainShell(state: AppState) {
    val tabs = listOf("tabBar.home", "tabBar.schedule", "tabBar.clients", "tabBar.notifications", "tabBar.more")
    val labels = listOf("tabBar.home", "android.scheduleTab", "tabBar.clients", "android.notificationsTab", "tabBar.more")
    val icons = listOf(Icons.Rounded.Home, Icons.Rounded.CalendarMonth, Icons.Rounded.People, Icons.Rounded.Notifications, Icons.Rounded.MoreHoriz)
    Scaffold(containerColor = Soft, contentWindowInsets = WindowInsets(0,0,0,0), bottomBar = {
        // "Группы клиентов" keeps its Save button at the bottom, without the tab bar (design).
        if (!(state.tab == 4 && (state.groupsScreen || state.promotionsScreen))) NavigationBar(windowInsets = WindowInsets(0, 0, 0, 0)) {
            tabs.forEachIndexed { index, title ->
                NavigationBarItem(
                    modifier = Modifier.testTag("navigation-$index"),
                    selected = state.tab == index,
                    onClick = {
                        if (index == 1 && state.tab != 1) {
                            state.schedule.scheduleDay = kz.masterapp.core.today().toString()
                        }
                        if (index != 4) { state.bookingSettingsScreen = false; state.historyScreen = false; state.groupsScreen = false; state.promotionsScreen = false }
                        state.route = "main"
                        state.tab = index
                    },
                    icon = { BadgedBox(badge = { if (index == 3 && state.bookingRequests.hasUnread) Badge() }) { Icon(icons[index], null) } },
                    label = { Text(s(labels[index]), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                )
            }
        }
    }) { padding ->
        Box(Modifier.padding(padding)) {
            if (state.route == "client") ClientDetail(state) else when (state.tab) { 0 -> HomeScreen(state); 1 -> ScheduleScreen(state); 2 -> ClientsScreen(state); 3 -> NotificationsScreen(state); else -> MoreScreen(state) }
        }
    }
}
