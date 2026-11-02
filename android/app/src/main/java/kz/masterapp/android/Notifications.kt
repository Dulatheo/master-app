package kz.masterapp.android

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Duration
import java.time.Instant
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

private val InkText = Color(0xFF14181C)
private val Quiet = Color(0xFF9AA2AA)
private val Body = Color(0xFF5B646D)
private val When = Color(0xFF7B848D)
private val CancelTitle = Color(0xFFB0532F)
private val CancelIcon = Color(0xFFC0603A)
private val CancelTint = Color(0xFFFBEAE3)
private val NeutralTint = Color(0xFFEEF1F0)
private val DeepGreen = Color(0xFF0B7A58)

/** Next page of 20 starts loading when the 12th row of the current page is on screen. */
private fun notificationPrefetchIndex(count: Int) = if (count >= 12) ((count - 1) / 20) * 20 + 11 else -1

@Composable fun NotificationsScreen(state: AppState) {
    var filter by remember { mutableIntStateOf(0) }
    val filterName = listOf("all", "requests", "cancellations")[filter]
    val auto = state.bookingSettings.page?.autoConfirm == true
    LaunchedEffect(Unit) { state.bookingSettings.loadPage() }
    // The page and the custom services used to live in the workspace, so applying them reloaded the feed; keep that.
    LaunchedEffect(filterName, state.workspace, state.bookingSettings.page, state.bookingSettings.customServices) { state.loadNotifications(filterName) }
    Column(Modifier.fillMaxSize().background(Soft)) {
        Row(Modifier.fillMaxWidth().padding(start = 20.dp, end = 20.dp, top = 10.dp, bottom = 12.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(s("notifications.title"), color = InkText, fontSize = 25.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.4).sp)
        }
        Row(Modifier.padding(start = 16.dp, end = 16.dp, bottom = 14.dp), horizontalArrangement = Arrangement.spacedBy(7.dp)) {
            val labels = listOf("notifications.filterAll", if (auto) "notifications.filterBookings" else "notifications.filterRequests", "notifications.filterCancellations")
            labels.forEachIndexed { index, key ->
                val selected = filter == index
                val showCount = index == 1 && !auto && state.pendingRequestCount > 0
                Row(
                    Modifier.clip(RoundedCornerShape(999.dp)).background(if (selected) Green else Color.White).clickable { filter = index }.padding(horizontal = 14.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(s(key), color = if (selected) Color.White else Body, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                    if (showCount) Box(Modifier.height(18.dp).widthIn(min = 18.dp).clip(CircleShape).background(if (selected) Color.White else Green).padding(horizontal = 5.dp), contentAlignment = Alignment.Center) {
                        Text(state.pendingRequestCount.toString(), color = if (selected) Green else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold)
                    }
                }
            }
        }
        Refreshable(state, Modifier.weight(1f), refreshing = state.notificationsLoading && state.notificationsLoaded, onRefresh = { state.loadNotifications(filterName) }) {
            if (state.notifications.isEmpty() && !state.notificationsLoaded && state.error == null) {
                Box(Modifier.fillMaxSize().testTag("notifications-loading"), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Green)
                }
                return@Refreshable
            }
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp)) {
                if (state.notificationsLoaded && state.notifications.isEmpty()) item {
                    Text(s("notifications.emptyTitle"), Modifier.fillMaxWidth().padding(top = 60.dp).testTag("notifications-empty"), color = Quiet, fontSize = 14.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
                val prefetchAt = notificationPrefetchIndex(state.notifications.size)
                val groups = state.notifications.groupBy { dayOf(it.createdAt) }
                var cardIndex = 0
                groups.toList().forEachIndexed { groupIndex, (day, rows) ->
                    item(key = "day-$day") {
                        Text(
                            notificationDayTitle(day),
                            color = Quiet,
                            fontSize = 10.5.sp,
                            fontWeight = FontWeight.SemiBold,
                            letterSpacing = 1.05.sp,
                            modifier = Modifier.padding(start = 4.dp, end = 4.dp, top = if (groupIndex == 0) 0.dp else 16.dp, bottom = 8.dp),
                        )
                    }
                    rows.forEach { note ->
                        val index = cardIndex++
                        item(key = note.id + ":" + (note.readAt != null)) {
                            if (index == prefetchAt && state.notificationCursor != null) LaunchedEffect(prefetchAt) { state.loadNotifications(filterName, reset = false) }
                            NotificationCard(note, state, auto)
                            if (note != rows.last()) Spacer(Modifier.height(8.dp))
                        }
                    }
                }
            }
        }
    }
}

@Composable private fun NotificationCard(item: MasterNotification, state: AppState, auto: Boolean) {
    var declining by remember { mutableStateOf(false) }
    val style = notificationStyle(item, auto)
    val strike = item.kind != "booking_request"
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 16.dp, vertical = 15.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Box(Modifier.size(38.dp).clip(RoundedCornerShape(12.dp)).background(style.iconBackground), contentAlignment = Alignment.Center) {
                CalendarGlyph(style.cancelIcon, style.iconForeground)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(s(style.title), Modifier.weight(1f), color = style.titleColor, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    Text(notificationAgo(item.createdAt), color = Quiet, fontSize = 12.sp)
                    if (item.readAt == null) Box(Modifier.padding(start = 6.dp).size(7.dp).background(Green, CircleShape))
                }
                Text(item.event.clientName, color = InkText, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                val services = item.event.services.joinToString(" · ") { it.name }
                if (services.isNotEmpty()) Text(services, color = Body, fontSize = 13.sp, textDecoration = if (strike) TextDecoration.LineThrough else null)
                Text(notificationWhen(item), color = When, fontSize = 12.5.sp, textDecoration = if (strike) TextDecoration.LineThrough else null)
            }
        }
        if (style.actions) {
            val past = instant(item.event.start) <= Instant.now()
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Button(
                    { declining = true },
                    Modifier.weight(1f),
                    enabled = !state.busy,
                    shape = RoundedCornerShape(999.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Soft, contentColor = Body),
                    elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp),
                    contentPadding = PaddingValues(vertical = 12.dp),
                ) { Text(s("notifications.decline"), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold) }
                Button(
                    { state.respondToRequest(item.id, item.event.id, true, item.event.clientName) },
                    Modifier.weight(1f),
                    enabled = !state.busy && !past,
                    shape = RoundedCornerShape(999.dp),
                    colors = ButtonDefaults.buttonColors(containerColor = Green),
                    elevation = ButtonDefaults.buttonElevation(0.dp, 0.dp, 0.dp),
                    contentPadding = PaddingValues(vertical = 12.dp),
                ) { Text(s("notifications.confirm"), fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold) }
            }
        }
        style.status?.let { key ->
            Text(s(key), color = style.statusForeground, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.clip(RoundedCornerShape(999.dp)).background(style.statusBackground).padding(horizontal = 12.dp, vertical = 6.dp))
        }
    }
    if (declining) AlertDialog(onDismissRequest = { declining = false }, text = { Text(s("request.declineConfirm", item.event.clientName)) },
        confirmButton = {
            TextButton({
                declining = false
                state.respondToRequest(item.id, item.event.id, false, item.event.clientName)
            }, Modifier.testTag("notification-decline-confirm")) { Text(s("notifications.decline")) }
        },
        dismissButton = { TextButton({ declining = false }) { Text(s("registration.cancel")) } })
}

private data class NotificationStyle(
    val title: String, val titleColor: Color, val iconBackground: Color, val iconForeground: Color, val cancelIcon: Boolean,
    val actions: Boolean, val status: String?, val statusBackground: Color, val statusForeground: Color,
)

private fun notificationStyle(item: MasterNotification, auto: Boolean): NotificationStyle = when (item.kind) {
    "request_cancelled" -> NotificationStyle("notifications.requestCancelled", When, NeutralTint, When, true, false, null, Soft, When)
    "booking_cancelled" -> NotificationStyle("notifications.bookingCancelled", CancelTitle, CancelTint, CancelIcon, true, false, "notifications.slotFreed", Soft, When)
    else -> {
        val confirmed = item.event.status != "pending" && item.event.status != "cancelled"
        val declined = item.event.status == "cancelled"
        val autoRow = auto && !declined
        NotificationStyle(
            if (autoRow) "notifications.clientBooked" else "notifications.bookingRequest",
            DeepGreen, Mint, Green, false,
            item.event.status == "pending" && !auto,
            when {
                autoRow -> "notifications.autoConfirmed"
                confirmed -> "notifications.confirmed"
                declined -> "notifications.declined"
                else -> null
            },
            if (autoRow || confirmed) Mint else Soft,
            if (autoRow || confirmed) DeepGreen else When,
        )
    }
}

@Composable private fun notificationDayTitle(day: LocalDate): String {
    val today = today()
    return when (day) {
        today -> s("notifications.today")
        today.minusDays(1) -> s("notifications.yesterday")
        else -> day.format(DateTimeFormatter.ofPattern("d MMMM", Locale.forLanguageTag(LocalLanguage.current)))
    }.uppercase(Locale.forLanguageTag(LocalLanguage.current))
}

@Composable private fun notificationAgo(createdAt: String): String {
    val time = instant(createdAt).atZone(masterZone)
    val now = java.time.ZonedDateTime.now(masterZone)
    if (time.toLocalDate() != now.toLocalDate()) return timeOf(createdAt)
    val minutes = Duration.between(time.toInstant(), now.toInstant()).toMinutes().coerceAtLeast(1)
    return if (minutes < 60) s("notifications.minutesAgo", minutes) else s("notifications.hoursAgo", minutes / 60)
}

@Composable private fun notificationWhen(item: MasterNotification): String {
    val start = instant(item.event.start).atZone(masterZone)
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val weekday = start.format(DateTimeFormatter.ofPattern("EE", locale)).replace(".", "").lowercase(locale)
    val date = start.format(DateTimeFormatter.ofPattern("d MMMM", locale))
    val price = if (item.kind == "booking_request" && item.event.cost > 0) " · ${money(item.event.cost)}" else ""
    return "$weekday $date · ${timeOf(item.event.start)} – ${timeOf(item.event.end)}$price"
}

@Composable private fun CalendarGlyph(cancel: Boolean, color: Color) {
    Canvas(Modifier.size(20.dp)) {
        val stroke = Stroke(width = 1.6.dp.toPx(), cap = StrokeCap.Round, join = androidx.compose.ui.graphics.StrokeJoin.Round)
        fun x(value: Float) = size.width * value / 22f
        fun y(value: Float) = size.height * value / 22f
        drawRoundRect(color, Offset(x(3f), y(4.5f)), Size(x(16f), y(15f)), CornerRadius(x(3f)), style = stroke)
        drawLine(color, Offset(x(3f), y(9.4f)), Offset(x(19f), y(9.4f)), stroke.width, StrokeCap.Round)
        drawLine(color, Offset(x(7.5f), y(2.6f)), Offset(x(7.5f), y(6f)), stroke.width, StrokeCap.Round)
        drawLine(color, Offset(x(14.5f), y(2.6f)), Offset(x(14.5f), y(6f)), stroke.width, StrokeCap.Round)
        if (cancel) {
            drawLine(color, Offset(x(9f), y(12.5f)), Offset(x(13f), y(16.5f)), stroke.width, StrokeCap.Round)
            drawLine(color, Offset(x(13f), y(12.5f)), Offset(x(9f), y(16.5f)), stroke.width, StrokeCap.Round)
        } else {
            drawLine(color, Offset(x(11f), y(12f)), Offset(x(11f), y(17f)), stroke.width, StrokeCap.Round)
            drawLine(color, Offset(x(8.5f), y(14.5f)), Offset(x(13.5f), y(14.5f)), stroke.width, StrokeCap.Round)
        }
    }
}
