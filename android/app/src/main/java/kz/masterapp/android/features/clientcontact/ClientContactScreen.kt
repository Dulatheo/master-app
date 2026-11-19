package kz.masterapp.android.features.clientcontact

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.Action
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.AuthPhoneField
import kz.masterapp.android.Ink
import kz.masterapp.android.Muted
import kz.masterapp.android.PageTop
import kz.masterapp.android.Soft
import kz.masterapp.android.nationalPhone
import kz.masterapp.android.s
import kz.masterapp.core.ClientContact

/**
 * More → "Message me" button: whether the clients' WhatsApp reminders get a "Write to the master"
 * button, and the number it opens. Saved on the server, as on iOS (`ClientContactView.swift`).
 */
@Composable fun ClientContactScreen(dependencies: AppDependencies) {
    val store = dependencies.clientContact
    val router = dependencies.router
    val session = dependencies.session
    BackHandler { router.clientContactScreen = false }
    // Read afresh on every open, so nothing of an earlier session (another master) is shown or saved.
    LaunchedEffect(Unit) { store.reset(); store.load() }
    val saved = store.contact
    // The edits; the server's values fill them once they arrive, until the master touches them.
    var enabled by remember(saved) { mutableStateOf(saved?.enabled ?: false) }
    var number by remember(saved) { mutableStateOf(nationalPhone(saved?.phone ?: "")) }
    val edited = if (number.length == 10) ClientContact(enabled, "+7$number") else null
    Column(Modifier.fillMaxSize().background(Soft).testTag("client-contact")) {
        PageTop(s("clientContact.title"), { router.clientContactScreen = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 18.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text(s("clientContact.toggle"), Modifier.weight(1f), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                    Switch(enabled, { enabled = it }, Modifier.testTag("client-contact-toggle"))
                }
                Column(Modifier.alpha(if (enabled) 1f else 0.5f).testTag("client-contact-phone"), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(s("clientContact.phoneLabel"), color = Muted, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                    AuthPhoneField(number) { number = nationalPhone(it) }
                }
            }
            Text(s("clientContact.hint"), Modifier.padding(horizontal = 4.dp), color = Muted, fontSize = 13.sp, lineHeight = 18.sp)
        }
        Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Action(s("more.saveChanges"), enabled = !session.busy && saved != null && edited != null && edited != saved) {
                edited?.let { next -> store.save(next) {} }
            }
        }
    }
}
