package kz.masterapp.android.features.clientcontact

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.ExpandMore
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.Green
import kz.masterapp.android.Ink
import kz.masterapp.android.Muted
import kz.masterapp.android.features.subscription.PremiumBadge
import kz.masterapp.android.s
import kz.masterapp.core.reminderLeads

/** "When to send the reminder" as a row with a menu; [onLocked] runs instead of the menu without Premium. */
@Composable fun ReminderLeadPicker(title: String, selected: String, enabled: Boolean = true, locked: Boolean = false, onLocked: () -> Unit = {}, onSelect: (String) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Row(Modifier.fillMaxWidth().clickable(enabled = enabled) { if (locked) onLocked() else open = true }.padding(vertical = 6.dp).testTag("reminder-lead"),
            horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
            Row(Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, Modifier.weight(1f, fill = false), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                if (locked) PremiumBadge()
            }
            Text(s("reminderLead.$selected"), color = if (enabled && !locked) Green else Muted, fontSize = 14.sp)
            Icon(Icons.Rounded.ExpandMore, null, Modifier.size(18.dp), tint = Muted)
        }
        DropdownMenu(open, { open = false }) {
            reminderLeads.forEach { lead ->
                DropdownMenuItem({ Text(s("reminderLead.$lead")) }, { open = false; onSelect(lead) })
            }
        }
    }
}

/** Booking settings → the reminders' default time. Saves at once, like the toggles around it. */
@Composable fun ReminderDefaultSection(dependencies: AppDependencies) {
    val store = dependencies.reminderSettings
    LaunchedEffect(Unit) { store.load() }
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        ReminderLeadPicker(s("reminderLead.title"), store.lead, enabled = !dependencies.session.busy && store.loaded,
            locked = dependencies.subscription.isLocked, onLocked = { dependencies.router.openPaywall() }) { store.save(it) }
        Text(s("reminderLead.hint"), color = Muted, style = MaterialTheme.typography.bodySmall)
    }
}
