package kz.masterapp.android.features.notifications

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.Action
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.Ink
import kz.masterapp.android.Muted
import kz.masterapp.android.PageTop
import kz.masterapp.android.PushDisabledBanner
import kz.masterapp.android.Soft
import kz.masterapp.android.s

/** More → Notifications: which events push to the master's phones, saved on the server (as on iOS). */
@Composable fun NotificationSettingsScreen(dependencies: AppDependencies) {
    val push = dependencies.push
    val router = dependencies.router
    val session = dependencies.session
    BackHandler { router.notificationSettingsScreen = false }
    LaunchedEffect(Unit) { push.loadSettings() }
    // The edits; the server's values replace them while the master has not touched a toggle.
    var draft by remember { mutableStateOf<kz.masterapp.core.PushSettings?>(null) }
    val shown = draft ?: push.settings
    Column(Modifier.fillMaxSize().background(Soft).testTag("notification-settings")) {
        PageTop(s("more.notifications"), { router.notificationSettingsScreen = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            // The toggles do nothing while the phone blocks the app's notifications; this card stays until they are on.
            if (push.permissionOff) PushDisabledBanner(push, dismissible = false)
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp, vertical = 2.dp)) {
                ToggleRow(s("more.notifyBookingRequestsToggle"), shown.bookingRequests, "push-requests") { draft = shown.copy(bookingRequests = it) }
                HorizontalDivider(color = Color(0xFFF1F5F3))
                ToggleRow(s("notifications.filterCancellations"), shown.cancellations, "push-cancellations") { draft = shown.copy(cancellations = it) }
                HorizontalDivider(color = Color(0xFFF1F5F3))
                ToggleRow(s("more.notifyConfirmationsToggle"), shown.confirmations, "push-confirmations") { draft = shown.copy(confirmations = it) }
            }
            Text(s("more.notificationsHint"), Modifier.padding(horizontal = 4.dp), color = Muted, fontSize = 13.sp, lineHeight = 18.sp)
        }
        Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Action(s("more.saveChanges"), enabled = !session.busy && draft != null && draft != push.settings) {
                draft?.let { next -> push.saveSettings(next) { draft = null; router.notificationSettingsScreen = false } }
            }
        }
    }
}

@Composable private fun ToggleRow(label: String, checked: Boolean, tag: String, onChange: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 10.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, Modifier.weight(1f), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
        Switch(checked, onChange, Modifier.testTag(tag))
    }
}
