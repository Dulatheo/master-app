package kz.masterapp.android

import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.ui.Alignment
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.*
import androidx.compose.ui.graphics.Color
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.features.bookings.bookingsViewModel
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant

@Composable fun EventCard(event: Event, dependencies: AppDependencies, showDate: Boolean = false, allowChanges: Boolean = true) {
    val vm = bookingsViewModel(dependencies)
    var cancel by remember { mutableStateOf(false) }
    var expanded by remember { mutableStateOf(false) }
    CardBlock {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text("${timeOf(event.start)} – ${timeOf(event.end)}", color = if (event.kind == "break") Muted else serviceTint(event.services.firstOrNull()), fontWeight = FontWeight.Bold)
            if (event.kind == "booking") Text(money(event.cost), fontWeight = FontWeight.SemiBold)
        }
        if (showDate) Hint(dateLabel(dayOf(event.start).toString(), LocalLanguage.current))
        Heading(if (event.kind == "break") s("schedule.breakLabel") else event.clientName)
        if (event.services.isNotEmpty()) Hint(event.services.joinToString(" · ") { it.name } + " · ${event.minutes} " + s("home.minutes"))
        event.workplace?.let { Hint(it.label) }
        if (event.note.isNotBlank()) {
            Text(event.note, maxLines = if (expanded) Int.MAX_VALUE else 2, modifier = Modifier.clickable { expanded = !expanded }, fontSize = 14.sp)
            if (!expanded && event.note.length > 80) TextButton({ expanded = true }) { Text(s("appointment.more")) }
        }
        if (event.status == "pending" && allowChanges) {
            Hint(s("bookingPage.pending"))
            val past = instant(event.start) <= Instant.now()
            if (past) Hint(s("bookingPage.pastRequest"))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button({ vm.confirm(event) }, enabled = !vm.busy && !past) { Text(s("notifications.confirm")) }
                TextButton({ cancel = true }, enabled = !vm.busy) { Text(s("notifications.decline")) }
            }
        } else if (event.status == "cancelled") Hint(s("backend.cancelled"))
        else if (allowChanges && event.kind == "booking") TextButton({ cancel = true }, enabled = !vm.busy) { Text(s("appointmentCancellation.action"), color = MaterialTheme.colorScheme.error) }
    }
    if (cancel) Confirm(s("appointmentCancellation.title"), s("appointmentCancellation.message", event.clientName), s("appointmentCancellation.confirm"), { cancel = false }) {
        cancel = false; vm.cancel(event) {}
    }
}
