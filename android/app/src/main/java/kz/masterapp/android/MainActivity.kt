package kz.masterapp.android

import android.Manifest
import android.content.Intent
import android.os.Bundle
import androidx.activity.result.contract.ActivityResultContracts
import androidx.activity.viewModels
import androidx.lifecycle.lifecycleScope
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.launch
import kz.masterapp.android.features.notifications.PushTap
import kz.masterapp.android.features.appupdate.AppUpdateScreen
import kz.masterapp.android.push.PushEvents
import kz.masterapp.android.push.PushSetup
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
import kotlinx.coroutines.delay
import kz.masterapp.android.features.clients.ClientDetail
import kz.masterapp.android.features.clients.ClientsScreen
import kz.masterapp.android.features.newappointment.BookingScreen
import kz.masterapp.android.features.notifications.NotificationsScreen
import kz.masterapp.android.features.notifications.notificationsViewModel
import kz.masterapp.android.features.schedule.ScheduleScreen
import kz.masterapp.android.features.schedule.TimelineCreateOverlay
import kz.masterapp.android.features.schedule.scheduleViewModel
import kz.masterapp.android.features.subscription.PaywallScreen
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant

class MainActivity : ComponentActivity() {
    private val app: AppViewModel by viewModels()
    /** Android 13+: the answer to the notification permission, asked once when the tabs first show. */
    private val askPermission = registerForActivityResult(ActivityResultContracts.RequestPermission()) { app.dependencies.push.permissionAsked() }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        setContent { App(app.dependencies) }
        val dependencies = app.dependencies
        val push = dependencies.push
        PushSetup.createChannel(this, dependencies.language.current)
        PushEvents.onToken = { push.tokenChanged(it) }
        PushEvents.onMessage = { push.didReceiveInForeground() }
        // A recreated Activity keeps its intent; the tap was handled the first time.
        if (savedInstanceState == null) openPush(intent)
        // Each return to the app with the tabs up: the permission, the token, a tap that waited.
        lifecycleScope.launch {
            repeatOnLifecycle(Lifecycle.State.RESUMED) {
                snapshotFlow { dependencies.updates.checked && dependencies.updates.offer == null && dependencies.session.signedIn && dependencies.session.workspace?.master?.profileComplete == true }
                    .collect { ready ->
                        if (!ready) return@collect
                        if (push.shouldAskPermission) askPermission.launch(Manifest.permission.POST_NOTIFICATIONS) else push.sessionReady()
                    }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        openPush(intent)
    }

    override fun onDestroy() {
        if (isFinishing) { PushEvents.onToken = null; PushEvents.onMessage = null }
        super.onDestroy()
    }

    private fun openPush(intent: Intent?) {
        val tap = PushTap.from(intent?.extras) ?: return
        intent?.removeExtra(PushTap.TYPE)
        app.dependencies.push.didTap(tap)
    }
}
/** [splash] shows the static launch icon during the initial load (off in screen tests). */
@Composable fun App(dependencies: AppDependencies, splash: Boolean = true) {
    val session = dependencies.session
    val router = dependencies.router
    val context = androidx.compose.ui.platform.LocalContext.current
    val translations = remember { Translations(context) }
    val lang = dependencies.language.current
    CompositionLocalProvider(LocalLanguage provides lang, LocalStrings provides { key, args -> translations.text(lang, key, *args) }) {
        MasterTheme {
            val updates = dependencies.updates
            val updateScope = rememberCoroutineScope()
            val owner = LocalLifecycleOwner.current
            DisposableEffect(owner, dependencies) {
                // The update check and the workspace refresh run side by side; the gate only covers the screen.
                val observer = LifecycleEventObserver { _, event ->
                    if (event != Lifecycle.Event.ON_RESUME) return@LifecycleEventObserver
                    if (updates.checked) updateScope.launch { updates.check() }
                    if (session.signedIn && session.workspace != null) session.refresh()
                }
                owner.lifecycle.addObserver(observer)
                onDispose { owner.lifecycle.removeObserver(observer) }
            }
            Surface(Modifier.fillMaxSize(), color = Soft) {
                if (!updates.checked) {
                    CircularProgressIndicator()
                } else if (updates.offer != null) {
                    AppUpdateScreen(updates, updates.offer!!, lang)
                } else {
                Column(Modifier.fillMaxSize().windowInsetsPadding(WindowInsets.safeDrawing).imePadding()) {
                    if (session.busy) LinearProgressIndicator(Modifier.fillMaxWidth())
                    when {
                        !session.signedIn -> when {
                            !dependencies.registration.introSeen -> OnboardingScreen(dependencies)
                            session.challenge != null -> SignInCodeScreen(dependencies)
                            else -> AuthScreen(dependencies)
                        }
                        session.workspace == null -> Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(20.dp)) {
                            Title("Jazu"); Text(s(if (session.busy) "backend.loading" else "android.retryLoad"))
                            Action(s("backend.retry"), !session.busy) { session.refresh() }
                            TextButton({ session.logout() }, enabled = !session.busy) { Text(s("more.logOut")) }
                        }
                        session.workspace?.master?.profileComplete == false || router.route == "profile" -> ProfileScreen(dependencies)
                        router.route == "welcome" -> RegistrationDoneScreen(dependencies)
                        router.route == "booking" -> BookingScreen(dependencies)
                        router.route == "intro" -> OnboardingScreen(dependencies, replay = true)
                        else -> MainShell(dependencies)
                    }
                }
                // Above the tab bar: the timeline's quick-create sheet and its dim.
                TimelineCreateOverlay(dependencies)
                // A tapped push about a cancellation opens that visit over whatever is showing, the booking form too.
                val push = dependencies.push
                if (session.signedIn && session.workspace != null) push.openedVisit?.let { event -> AppointmentSheet(dependencies, event) { push.openedVisit = null } }
                if (router.showBookingQr) BookingQr(dependencies)
                // The Premium paywall covers the whole app, the tab bar too.
                router.paywall?.let { route -> if (session.signedIn && session.workspace != null) PaywallScreen(dependencies, route) }
                AddressChangeReview(dependencies)
                if (session.error != null) {
                    val error = session.error!!
                    AlertDialog(onDismissRequest = { session.error = null }, title = { Text(s("backend.errorTitle")) },
                        text = { Text(s(error.key) + (error.detail?.let { "\n\n$it" } ?: "")) },
                        confirmButton = { TextButton({ session.error = null }) { Text(s("newAppointment.ok")) } })
                }
                if (session.notice != null) AlertDialog(onDismissRequest = { session.notice = null }, text = { Text(s(session.notice!!)) },
                    confirmButton = { TextButton({ session.notice = null }) { Text(s("newAppointment.ok")) } })
                SuccessBannerHost(session)
                }
                var splashVisible by rememberSaveable { mutableStateOf(splash) }
                if (splashVisible) {
                    SplashScreen(loading = !updates.checked || (updates.offer == null && session.signedIn && session.workspace == null && session.error == null)) { splashVisible = false }
                }
            }
        }
    }
}
@Composable fun MainShell(dependencies: AppDependencies) {
    val router = dependencies.router
    // The plan decides which features open the paywall, on every tab.
    LaunchedEffect(Unit) { dependencies.subscription.load() }
    val schedule = scheduleViewModel(dependencies)
    val notifications = notificationsViewModel(dependencies)
    val tabs = listOf("tabBar.home", "tabBar.schedule", "tabBar.clients", "tabBar.notifications", "tabBar.more")
    val labels = listOf("tabBar.home", "android.scheduleTab", "tabBar.clients", "android.notificationsTab", "tabBar.more")
    val icons = listOf(Icons.Rounded.Home, Icons.Rounded.CalendarMonth, Icons.Rounded.People, Icons.Rounded.Notifications, Icons.Rounded.MoreHoriz)
    Scaffold(containerColor = Soft, contentWindowInsets = WindowInsets(0,0,0,0), bottomBar = {
        // "Группы клиентов" keeps its Save button at the bottom, without the tab bar (design).
        if (!(router.tab == 4 && (router.groupsScreen || router.promotionsScreen || router.expensesScreen || router.reportScreen || router.subscriptionScreen))) NavigationBar(windowInsets = WindowInsets(0, 0, 0, 0)) {
            tabs.forEachIndexed { index, title ->
                NavigationBarItem(
                    modifier = Modifier.testTag("navigation-$index"),
                    selected = router.tab == index,
                    onClick = {
                        if (index == 1 && router.tab != 1) schedule.resetScheduleDay()
                        router.selectTab(index)
                    },
                    icon = { BadgedBox(badge = { if (index == 3 && notifications.hasUnread) Badge() }) { Icon(icons[index], null) } },
                    label = { Text(s(labels[index]), maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis) },
                )
            }
        }
    }) { padding ->
        Box(Modifier.padding(padding)) {
            if (router.route == "client") ClientDetail(dependencies) else when (router.tab) { 0 -> HomeScreen(dependencies); 1 -> ScheduleScreen(dependencies); 2 -> ClientsScreen(dependencies); 3 -> NotificationsScreen(dependencies); else -> MoreScreen(dependencies) }
        }
    }
    // The master has seen the notifications: the shown ones (and the launcher dot) go.
    LaunchedEffect(router.tab) { if (router.tab == 3) dependencies.push.inboxOpened() }
}
