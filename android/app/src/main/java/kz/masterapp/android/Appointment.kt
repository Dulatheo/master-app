@file:OptIn(ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Instant
import java.time.format.DateTimeFormatter
import java.util.Locale

// The appointment details sheet shared by Home, the Schedule list and
// Appointment history, plus the status styling those lists use.

private val Label = Color(0xFF5B646D)
private val Faint = Color(0xFF9AA2AA)
private val WarningText = Color(0xFFB0532F)
private val WarningTint = Color(0xFFFBEAE3)
private val WarningFill = Color(0xFFD9653B)
private val DoneText = Color(0xFF0B7A58)
val OffCard = Color(0xFFF7F9F8)
val OffBorder = Color(0xFFD5DDD9)
val OffBar = Color(0xFFC3CBC7)

/** Where an appointment stands right now: status pill, row styling and the one action the sheet offers. */
enum class AppointmentStatus(val key: String, val foreground: Color, val background: Color) {
    PENDING("bookingPage.pending", Color(0xFF2F6FBF), Color(0xFFE6EFFB)),
    UPCOMING("appointment.statusUpcoming", Color(0xFF2F6FBF), Color(0xFFE6EFFB)),
    DONE("appointment.statusDone", DoneText, Mint),
    CANCELLED("appointment.statusCancelled", Muted, Color(0xFFF1F3F5)),
    NO_SHOW("history.statusNoShow", WarningText, WarningTint);

    /** Cancelled and missed visits are shown struck through and earn nothing. */
    val off: Boolean get() = this == CANCELLED || this == NO_SHOW
}

fun Event.appointmentStatus(now: Instant = Instant.now()): AppointmentStatus = when (status) {
    "cancelled" -> AppointmentStatus.CANCELLED
    "no_show" -> AppointmentStatus.NO_SHOW
    "pending" -> AppointmentStatus.PENDING
    else -> if (instant(end) <= now) AppointmentStatus.DONE else AppointmentStatus.UPCOMING
}

@Composable fun AppointmentStatusPill(status: AppointmentStatus, large: Boolean = false) {
    Text(s(status.key), Modifier.clip(RoundedCornerShape(999.dp)).background(status.background)
        .padding(horizontal = if (large) 10.dp else 8.dp, vertical = if (large) 4.dp else 2.dp),
        color = status.foreground, fontSize = if (large) 12.sp else 10.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
}

/** Dashed outline for cancelled / missed rows. */
fun Modifier.dashedBorder(color: Color, radius: Dp, width: Dp = 1.5.dp) = drawWithContent {
    drawContent()
    val stroke = width.toPx()
    drawRoundRect(color, topLeft = androidx.compose.ui.geometry.Offset(stroke / 2, stroke / 2),
        size = androidx.compose.ui.geometry.Size(size.width - stroke, size.height - stroke), cornerRadius = CornerRadius(radius.toPx()),
        style = Stroke(stroke, pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx()))))
}

/** Compact visit length as in the design: "45 мин", "1 ч", "1 ч 30". */
@Composable fun durationLabel(minutes: Long): String {
    if (minutes < 60) return s("common.minutesShort", minutes)
    val hours = s("common.durationHours", minutes / 60)
    return if (minutes % 60 == 0L) hours else "$hours ${minutes % 60}"
}

/** Day list of appointments and breaks (Home and the Schedule list); tapping a booking opens its sheet. */
@Composable fun AppointmentList(state: AppState, events: List<Event>) {
    var selected by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        events.forEach { event -> AppointmentRow(event) { if (event.kind == "booking") selected = event.id } }
    }
    events.firstOrNull { it.id == selected }?.let { event -> AppointmentSheet(state, event) { selected = null } }
}

/**
 * One row as in the design: service stripe, time tile, client and service, price, and a
 * status tag for cancelled / missed / unconfirmed visits. Address and notes live in the sheet.
 */
@Composable fun AppointmentRow(event: Event, onClick: () -> Unit) {
    val isBreak = event.kind == "break"
    val status = event.appointmentStatus()
    val off = !isBreak && status.off
    val strike = if (off) TextDecoration.LineThrough else TextDecoration.None
    val shape = RoundedCornerShape(18.dp)
    Row(Modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(shape).background(if (off) OffCard else Color.White)
        .dashedBorder(if (off) OffBorder else Color.Transparent, 18.dp).clickable(enabled = !isBreak, onClick = onClick)
        .testTag("event-${event.id}").padding(start = 10.dp, end = 14.dp, top = 7.dp, bottom = 7.dp),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.padding(vertical = 2.dp).width(4.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp))
            .background(if (off || isBreak) OffBar else serviceTint(event.services.firstOrNull())))
        Box(Modifier.size(50.dp, 42.dp).clip(RoundedCornerShape(14.dp)).background(Soft), contentAlignment = Alignment.Center) {
            Text(timeOf(event.start), color = if (off) Faint else Ink, fontSize = 12.sp, fontWeight = FontWeight.Bold, textDecoration = strike)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(if (isBreak) s("schedule.breakLabel") else event.clientName, color = if (off) Muted else Ink, fontSize = 14.sp,
                fontWeight = FontWeight.SemiBold, textDecoration = strike, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
            Text((if (isBreak) "" else event.services.joinToString(", ") { it.name } + " · ") + durationLabel(event.minutes),
                color = Muted, fontSize = 12.sp, maxLines = 1, overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(if (isBreak) s("schedule.breakLabel").lowercase() else grouped(event.cost) + " ₸", color = Muted, fontSize = 12.sp,
                fontWeight = FontWeight.SemiBold, textDecoration = strike)
            if (off || status == AppointmentStatus.PENDING && !isBreak) AppointmentStatusPill(status)
        }
    }
}

private fun grouped(minor: Long): String = PriceGroupingTransformation().filter(AnnotatedString(priceInput(minor))).text.text

/**
 * Details of one appointment with the action that fits its status: cancel an upcoming one,
 * mark a finished one as a no-show, restore a cancelled future one, or return a no-show to
 * completed. Destructive actions ask for confirmation; each success closes with a banner.
 */
@Composable fun AppointmentSheet(state: AppState, event: Event, onDismiss: () -> Unit) {
    // Always open fully, so the action buttons at the bottom are visible without dragging.
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)) {
        AppointmentDetail(state, event, onDismiss)
    }
}

@Composable private fun AppointmentDetail(state: AppState, event: Event, onDone: () -> Unit) {
    var confirming by remember(event.id, event.status) { mutableStateOf(false) }
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val status = event.appointmentStatus()
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 24.dp).testTag("appointment-detail")) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(event.clientName, color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)
                if (event.clientPhone.isNotBlank()) Text("+7 " + KazakhstanPhoneMask().filter(AnnotatedString(nationalPhone(event.clientPhone))).text.text, color = Faint, fontSize = 13.sp)
            }
            AppointmentStatusPill(status, large = true)
        }
        Column(Modifier.padding(top = 18.dp).fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Soft).padding(horizontal = 14.dp, vertical = 4.dp)) {
            DetailRow(s("history.detailService")) {
                Row(horizontalArrangement = Arrangement.spacedBy(7.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(8.dp).clip(RoundedCornerShape(4.dp)).background(serviceTint(event.services.firstOrNull())))
                    Text(event.services.joinToString(", ") { it.name }, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
                }
            }
            HorizontalDivider(color = Color(0xFFE6ECE9))
            DetailRow(s("history.detailDate")) { Text(dayOf(event.start).format(DateTimeFormatter.ofPattern("d MMM, EEEE", locale)), fontWeight = FontWeight.SemiBold) }
            HorizontalDivider(color = Color(0xFFE6ECE9))
            DetailRow(s("history.detailTime")) { Text("${timeOf(event.start)} – ${timeOf(event.end)} · ${durationLabel(event.minutes)}", fontWeight = FontWeight.SemiBold) }
            HorizontalDivider(color = Color(0xFFE6ECE9))
            event.workplace?.let { place ->
                DetailRow(s("history.detailAddress")) { Text(place.label, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End) }
                HorizontalDivider(color = Color(0xFFE6ECE9))
            }
            DetailRow(s("history.detailPrice")) {
                Text(grouped(event.cost) + " ₸", fontWeight = FontWeight.Bold, textDecoration = if (status.off) TextDecoration.LineThrough else TextDecoration.None)
            }
        }
        if (event.note.isNotBlank()) Text(buildAnnotatedString {
            pushStyle(SpanStyle(color = Ink, fontWeight = FontWeight.SemiBold)); append(s("history.detailNote") + " "); pop()
            append(event.note)
        }, Modifier.padding(top = 12.dp), color = Label, fontSize = 13.sp, lineHeight = 19.sp)
        Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val enabled = !state.busy
            when (status) {
                AppointmentStatus.PENDING, AppointmentStatus.UPCOMING ->
                    if (confirming) Confirmation(s("appointment.cancelConfirm"), s("appointment.cancelYes"), enabled, { confirming = false }) {
                        state.mutate({ it.cancel(event.id) }) { state.showBanner("banner.appointmentCancelled"); onDone() }
                    } else SheetAction(s("appointment.cancel"), WarningText, WarningTint, enabled, Modifier.testTag("appointment-cancel")) { confirming = true }
                AppointmentStatus.DONE ->
                    if (confirming) Confirmation(s("appointment.noShowConfirm"), s("history.noShowYes"), enabled, { confirming = false }) {
                        state.setNoShow(event.id, true) { state.showBanner("banner.noShowMarked"); onDone() }
                    } else {
                        Text(s("appointment.noShowHint"), Modifier.fillMaxWidth(), color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
                        SheetAction(s("history.markNoShow"), WarningText, WarningTint, enabled, Modifier.testTag("appointment-mark-no-show")) { confirming = true }
                    }
                AppointmentStatus.CANCELLED -> if (instant(event.start) > Instant.now())
                    SheetAction(s("appointment.restore"), DoneText, Mint, enabled, Modifier.testTag("appointment-restore")) {
                        state.restoreBooking(event.id) { state.showBanner("banner.appointmentRestored"); onDone() }
                    }
                AppointmentStatus.NO_SHOW -> SheetAction(s("appointment.restoreDone"), DoneText, Mint, enabled, Modifier.testTag("appointment-restore-done")) {
                    state.setNoShow(event.id, false) { state.showBanner("banner.statusChanged"); onDone() }
                }
            }
        }
    }
}

@Composable private fun Confirmation(text: String, yes: String, enabled: Boolean, onBack: () -> Unit, onYes: () -> Unit) {
    Text(text, Modifier.fillMaxWidth(), color = Label, fontSize = 13.sp, textAlign = TextAlign.Center)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        SheetAction(s("appointment.back"), Label, Soft, enabled, Modifier.weight(1f), onBack)
        SheetAction(yes, Color.White, WarningFill, enabled, Modifier.weight(1f).testTag("appointment-confirm"), onYes)
    }
}

@Composable private fun DetailRow(title: String, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Label, fontSize = 13.5.sp)
        Spacer(Modifier.weight(1f))
        CompositionLocalProvider(LocalTextStyle provides LocalTextStyle.current.copy(fontSize = 13.5.sp, color = Ink)) { value() }
    }
}

@Composable private fun SheetAction(label: String, foreground: Color, background: Color, enabled: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Text(label, modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = 15.dp),
        color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}
