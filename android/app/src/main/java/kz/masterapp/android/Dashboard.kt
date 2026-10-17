package kz.masterapp.android

import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.background
import androidx.compose.ui.Alignment
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.AccountCircle
import androidx.compose.material.icons.rounded.DoneAll
import androidx.compose.ui.graphics.Color
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant

@Composable private fun visitDuration(minutes: Long): String {
    val language = LocalLanguage.current
    @Composable fun unit(value: Long, prefix: String): String {
        val suffix = if (language == "en") {
            if (value == 1L) "One" else "Many"
        } else when {
            value % 100 in 11L..14L -> "Many"
            value % 10 == 1L -> "One"
            value % 10 in 2L..4L -> "Few"
            else -> "Many"
        }
        return "$value " + s(prefix + suffix)
    }
    val parts = mutableListOf<String>()
    if (minutes >= 60) parts.add(unit(minutes / 60, "home.durationHour"))
    if (minutes % 60 > 0 || parts.isEmpty()) parts.add(unit(minutes % 60, "home.durationMinute"))
    return parts.joinToString(" ")
}

@Composable fun HomeScreen(state: AppState) {
    val w = state.workspace!!
    val visits = w.events.filter { it.kind == "booking" && it.status == "scheduled" && dayOf(it.start) == today() }.sortedBy { it.start }
    val pending = w.events.filter { it.status == "pending" }.sortedBy { it.start }
    val next = visits.firstOrNull { instant(it.start) > Instant.now() }
    val context = androidx.compose.ui.platform.LocalContext.current
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("tabBar.home"), trailing = { ToolbarAction(Icons.Rounded.AccountCircle, s("more.profile")) { state.tab = 4 } })
        Refreshable(state, Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(16.dp)) {
                item { Hint(dateLabel(today().toString(), LocalLanguage.current)); Title(s("home.greeting") + ", " + w.master.profile.firstName) }
                if (visits.isNotEmpty()) item {
                    // Equal width and height on every screen and font size: both cards take the taller one's height.
                    Row(Modifier.height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                        CardBlock(Modifier.weight(1f).fillMaxHeight(), color = Green) {
                            Text(s("home.clientsStat").uppercase(), color = Color.White.copy(alpha = .8f), fontSize = 11.sp, maxLines = 2)
                            Text("${visits.size}", color = Color.White, fontSize = 32.sp, fontWeight = FontWeight.Bold)
                            Text(money(visits.sumOf { it.cost }), color = Color.White.copy(alpha = .9f), fontSize = 13.sp)
                        }
                        CardBlock(Modifier.weight(1f).fillMaxHeight()) {
                            Text(s("home.untilVisitStat").uppercase(), color = Muted, fontSize = 11.sp, maxLines = 2)
                            Text(next?.let { val minutes = Duration.between(Instant.now(), instant(it.start)).toMinutes().coerceAtLeast(0)
                                visitDuration(minutes) } ?: "—", color = Green, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                        }
                    }
                }
                if (pending.isNotEmpty()) item { PendingRequestsSection(state, pending) }
                if (visits.isEmpty()) item {
                    Column(Modifier.fillMaxWidth().fillParentMaxHeight(if (pending.isEmpty()) .65f else .5f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(14.dp, Alignment.CenterVertically)) {
                        Heading(s("home.emptyTitle"))
                        Text(s("home.emptySubtitle"), color = Muted, fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            CompactAction(s("home.shareLink"), Modifier.weight(2.3f), primary = true) { shareBookingLink(context, state) }
                            CompactAction(s("home.showQRCode"), Modifier.weight(1f)) { openBookingQr(state) }
                        }
                    }
                } else {
                    item {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Heading(s("home.todayAppointments"))
                            AppointmentList(state, visits)
                        }
                    }
                }
            }
        }
        Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Button({ state.openBooking() }, enabled = !state.busy, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp),
                colors = ButtonDefaults.buttonColors()) { Text(s("home.addClient"), fontWeight = FontWeight.SemiBold) }
        }
    }
}
@Composable fun EventCard(event: Event, state: AppState, showDate: Boolean = false) {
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
        if (event.status == "pending") {
            Hint(s("bookingPage.pending"))
            val past = instant(event.start) <= Instant.now()
            if (past) Hint(s("bookingPage.pastRequest"))
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Button({ state.mutate({ it.confirm(event.id) }) }, enabled = !state.busy && !past) { Text(s("notifications.confirm")) }
                TextButton({ cancel = true }, enabled = !state.busy) { Text(s("notifications.decline")) }
            }
        } else if (event.status == "cancelled") Hint(s("backend.cancelled"))
        else if (event.kind == "booking") TextButton({ cancel = true }, enabled = !state.busy) { Text(s("appointmentCancellation.action"), color = MaterialTheme.colorScheme.error) }
    }
    if (cancel) Confirm(s("appointmentCancellation.title"), s("appointmentCancellation.message", event.clientName), s("appointmentCancellation.confirm"), { cancel = false }) {
        cancel = false; state.mutate({ it.cancel(event.id) }) { state.showBanner("banner.appointmentCancelled") }
    }
}
@Composable fun NotificationsScreen(state: AppState) {
    var filter by remember { mutableIntStateOf(0) }
    val events = state.workspace!!.events.filter { (it.status == "pending" && filter != 2) || (it.status == "cancelled" && filter != 1) }.sortedByDescending { it.start }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("notifications.title"), trailing = {
            ToolbarAction(Icons.Rounded.DoneAll, s("notifications.markAllRead"), state.unreadNotifications) { state.markNotificationsRead() }
        })
        Refreshable(state, Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                item { Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) { listOf("notifications.filterAll", "notifications.filterRequests", "notifications.filterCancellations").forEachIndexed { i, key -> FilterChip(filter == i, { filter = i }, { Text(s(key), fontSize = 12.sp) }) } } }
                if (events.isEmpty()) item {
                    val context = androidx.compose.ui.platform.LocalContext.current
                    CardBlock(Modifier.testTag("notifications-empty")) {
                        Heading(s("notifications.emptyTitle")); Hint(s("notifications.emptyShareHint"))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            CompactAction(s("home.shareLink"), Modifier.weight(1.4f), primary = true) { shareBookingLink(context, state) }
                            CompactAction(s("notifications.showQRCode"), Modifier.weight(1f)) { openBookingQr(state) }
                        }
                    }
                }
                items(events, key = { it.id }) { event ->
                    Column {
                        if ("${event.id}:${event.status}" !in state.readNotifications) Box(Modifier.padding(bottom = 5.dp).size(6.dp).background(Green, androidx.compose.foundation.shape.CircleShape))
                        EventCard(event, state, true)
                    }
                }
            }
        }
    }
}
