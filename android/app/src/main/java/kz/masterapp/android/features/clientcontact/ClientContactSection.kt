package kz.masterapp.android.features.clientcontact

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.ui.Alignment
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.Action
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.AuthPhoneField
import kz.masterapp.android.Ink
import kz.masterapp.android.Muted
import kz.masterapp.android.features.subscription.PremiumBadge
import kz.masterapp.android.nationalPhone
import kz.masterapp.android.s

/**
 * Booking settings → "Write to the master" in reminders: whether the clients' WhatsApp reminders
 * get the button, and the number it opens. The switch saves at once, like the booking toggles
 * above it; the number has its own save. As on iOS (`ClientContactView.swift`).
 */
@Composable fun ClientContactSection(dependencies: AppDependencies) {
    val store = dependencies.clientContact
    val session = dependencies.session
    // Read afresh on every open, so nothing of an earlier session (another master) is shown or saved.
    LaunchedEffect(Unit) { store.reset(); store.load() }
    val saved = store.contact
    // Reminders are Premium: without it turning the button on opens the paywall. The switch still shows the
    // saved state and can always be turned off: the link works while it is on.
    val locked = dependencies.subscription.isLocked
    val isOn = saved?.enabled == true
    var number by remember(saved) { mutableStateOf(nationalPhone(saved?.phone ?: "")) }
    Column(Modifier.testTag("client-contact"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Row(Modifier.fillMaxWidth().testTag("client-contact-toggle"), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                    Text(s("clientContact.toggle"), Modifier.weight(1f, fill = false), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                    if (locked) PremiumBadge()
                }
                Switch(isOn, { on ->
                    if (on && locked) dependencies.router.openPaywall() else saved?.let { store.save(it.copy(enabled = on), banner = false) }
                }, enabled = !session.busy && saved != null)
            }
            Text(s("clientContact.hint"), color = Muted, style = MaterialTheme.typography.bodySmall)
        }
        if (isOn && saved != null) {
            Column(Modifier.testTag("client-contact-phone"), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(s("clientContact.phoneLabel"), color = Muted, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                AuthPhoneField(number) { number = nationalPhone(it) }
                Text(s("clientContact.phoneHint"), color = Muted, style = MaterialTheme.typography.bodySmall)
                if (number.length == 10 && "+7$number" != saved.phone) {
                    Action(s("clientContact.savePhone"), enabled = !session.busy) { store.save(saved.copy(phone = "+7$number"), banner = true) }
                }
            }
        }
    }
}
