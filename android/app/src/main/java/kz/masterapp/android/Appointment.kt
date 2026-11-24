@file:OptIn(ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.compose.runtime.LaunchedEffect
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.border
import androidx.compose.material3.Icon
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.CheckCircle
import androidx.compose.material.icons.rounded.Lock
import androidx.compose.material.icons.rounded.Person
import androidx.compose.material.icons.rounded.Edit
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.Check
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.ImeAction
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
import kz.masterapp.android.features.bookings.BookingsViewModel
import kz.masterapp.android.features.bookings.bookingsViewModel
import kz.masterapp.core.*
import java.time.Instant
import java.time.format.DateTimeFormatter
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.platform.LocalContext
import kz.masterapp.android.features.support.queryValue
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
/** "Клиент подтвердил" in the visit sheet; the same green as iOS. */
private val ConfirmedGreen = Color(0xFF0B7A58)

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
@Composable fun AppointmentList(dependencies: AppDependencies, events: List<Event>) {
    var selected by remember { mutableStateOf<String?>(null) }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        events.forEach { event -> AppointmentRow(event) { if (event.kind == "booking") selected = event.id } }
    }
    events.firstOrNull { it.id == selected }?.let { event -> AppointmentSheet(dependencies, event) { selected = null } }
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
@Composable fun AppointmentSheet(dependencies: AppDependencies, event: Event, startEditing: Boolean = false, onDismiss: () -> Unit) {
    // "В прошлый раз" opens that visit in place; "‹ Назад к записи" returns.
    var shownId by remember(event.id) { mutableStateOf(event.id) }
    var editing by remember(event.id) { mutableStateOf(startEditing) }
    val vm = bookingsViewModel(dependencies)
    val shown = vm.event(shownId) ?: event.takeIf { it.id == shownId } ?: event
    // A future visit's "В прошлый раз" needs the client's earlier visits.
    LaunchedEffect(event.id) { vm.loadVisitsFor(event) }
    // Always open fully, so the action buttons at the bottom are visible without dragging.
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)) {
        if (editing) NoteEditor(vm, shown) { editing = false }
        else AppointmentDetail(vm, shown, onDismiss, back = if (shownId != event.id) ({ shownId = event.id }) else null,
            openVisit = { shownId = it }, editNote = { editing = true })
    }
}

@Composable private fun AppointmentDetail(vm: BookingsViewModel, event: Event, onDone: () -> Unit, back: (() -> Unit)?, openVisit: (String) -> Unit, editNote: () -> Unit) {
    var confirming by remember(event.id, event.status) { mutableStateOf(false) }
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val status = event.appointmentStatus()
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 24.dp).testTag("appointment-detail")) {
        back?.let { Text("‹ " + s("visitNote.back"), Modifier.padding(bottom = 12.dp).clickable(onClick = it).testTag("visit-back"), color = Green, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold) }
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(event.clientName, color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)
                if (event.clientPhone.isNotBlank()) Text("+7 " + KazakhstanPhoneMask().filter(AnnotatedString(nationalPhone(event.clientPhone))).text.text, color = Faint, fontSize = 13.sp)
                if (event.clientConfirmedAt != null && (status == AppointmentStatus.UPCOMING || status == AppointmentStatus.PENDING)) {
                    Row(Modifier.padding(top = 3.dp).testTag("client-confirmed"), horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.CheckCircle, null, Modifier.size(15.dp), tint = ConfirmedGreen)
                        Text(s("appointment.clientConfirmed"), color = ConfirmedGreen, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold)
                    }
                }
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
            PriceRow(vm, event, status, editable = status == AppointmentStatus.DONE && back == null)
        }
        if (instant(event.start) > Instant.now() && (status == AppointmentStatus.UPCOMING || status == AppointmentStatus.PENDING)) VisitHistory(vm, event, openVisit)
        event.customerNote?.trim()?.takeIf { it.isNotEmpty() }?.let { comment ->
            Column(Modifier.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(s("visitNote.customerComment"), color = Faint, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
                Text("«$comment»", color = Secondary, fontSize = 13.5.sp, lineHeight = 19.sp, fontStyle = FontStyle.Italic)
            }
        }
        NoteBlock(event, status, editNote)
        Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val enabled = !vm.busy
            // A manual reminder, for free and Premium masters alike.
            if (status == AppointmentStatus.UPCOMING && !confirming && instant(event.start) > Instant.now()) {
                val context = LocalContext.current
                val message = clientReminderMessage(event.clientName, dayOf(event.start).format(DateTimeFormatter.ofPattern("EEEE, d MMMM", locale)),
                    timeOf(event.start), event.services.joinToString(", ") { it.name }, event.workplace?.label,
                    s("appointment.reminderMessage"), s("appointment.reminderAddress"))
                clientReminderUrl(event.clientPhone, message)?.let { url ->
                    SheetAction(s("appointment.remindWhatsApp"), DoneText, Mint, enabled, Modifier.testTag("appointment-remind-whatsapp"), icon = R.drawable.ic_whatsapp_remind) {
                        try { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) } catch (e: ActivityNotFoundException) { }
                    }
                }
            }
            when (status) {
                AppointmentStatus.PENDING, AppointmentStatus.UPCOMING ->
                    if (confirming) Confirmation(s("appointment.cancelConfirm"), s("appointment.cancelYes"), enabled, { confirming = false }) {
                        vm.cancel(event, onDone)
                    } else SheetAction(s("appointment.cancel"), WarningText, WarningTint, enabled, Modifier.testTag("appointment-cancel")) { confirming = true }
                AppointmentStatus.DONE ->
                    if (confirming) Confirmation(s("appointment.noShowConfirm"), s("history.noShowYes"), enabled, { confirming = false }) {
                        vm.markNoShow(event, onDone)
                    } else {
                        Text(s("appointment.noShowHint"), Modifier.fillMaxWidth(), color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
                        SheetAction(s("history.markNoShow"), WarningText, WarningTint, enabled, Modifier.testTag("appointment-mark-no-show")) { confirming = true }
                    }
                AppointmentStatus.CANCELLED -> if (instant(event.start) > Instant.now())
                    SheetAction(s("appointment.restore"), DoneText, Mint, enabled, Modifier.testTag("appointment-restore")) {
                        vm.restore(event, onDone)
                    }
                AppointmentStatus.NO_SHOW -> SheetAction(s("appointment.restoreDone"), DoneText, Mint, enabled, Modifier.testTag("appointment-restore-done")) {
                    vm.restoreDone(event, onDone)
                }
            }
        }
    }
}

/**
 * The WhatsApp reminder a master sends by hand from an upcoming booking. The greeting uses the
 * client's first name; the address goes on its own line when the booking has one.
 * [template] and [addressTemplate] are the copy with `%1$@`…`%4$@` and `%@`.
 */
fun clientReminderMessage(clientName: String, day: String, time: String, services: String, address: String?, template: String, addressTemplate: String): String {
    val name = clientName.trim().split(" ").firstOrNull()?.takeIf { it.isNotEmpty() } ?: clientName
    val text = format(template, arrayOf(name, day, time, services))
    return if (address.isNullOrBlank()) text else text + "\n" + format(addressTemplate, arrayOf(address))
}

/** A wa.me link with the text filled in; null without a phone number. */
fun clientReminderUrl(phone: String, message: String): String? {
    val digits = phone.filter(Char::isDigit)
    return if (digits.isEmpty()) null else "https://wa.me/$digits?text=${queryValue(message)}"
}

private val Secondary = Color(0xFF7B848D)
private val ChipBorder = Color(0xFFCFE5DA)

@Composable private fun Eyebrow(text: String) =
    Text(text.uppercase(), color = Faint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)

@Composable private fun noteHint(event: Event) = s(if (instant(event.start) <= Instant.now()) "visitNote.hintAfter" else "visitNote.hintBefore")

/** Text cut to [lines] with "Ещё" that reveals the rest. */
@Composable private fun Expandable(text: String, lines: Int, size: Float = 14f, tag: String = "") {
    var expanded by remember(text) { mutableStateOf(false) }
    var cut by remember(text) { mutableStateOf(false) }
    Text(text, Modifier.testTag(tag), color = Ink, fontSize = size.sp, lineHeight = (size * 1.4f).sp, maxLines = if (expanded) Int.MAX_VALUE else lines,
        overflow = TextOverflow.Ellipsis, onTextLayout = { if (!expanded) cut = it.hasVisualOverflow })
    if (cut && !expanded) Text(s("clientCard.more"), Modifier.padding(top = 4.dp).clickable { expanded = true }, color = Green, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
}

@Composable private fun NoteBlock(event: Event, status: AppointmentStatus, edit: () -> Unit) {
    val note = event.note.trim()
    val editable = status != AppointmentStatus.CANCELLED
    val shape = RoundedCornerShape(18.dp)
    if (note.isNotEmpty()) Column(Modifier.padding(top = 14.dp).fillMaxWidth().clip(shape).border(1.5.dp, Color(0xFFE3EBE7), shape)
        .clickable(enabled = editable, onClick = edit).padding(start = 16.dp, end = 16.dp, top = 13.dp, bottom = 14.dp).testTag("visit-note"),
        verticalArrangement = Arrangement.spacedBy(7.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.weight(1f)) { Eyebrow(s("clientCard.note")) }
            if (editable) Icon(Icons.Rounded.Edit, null, Modifier.size(16.dp), tint = Faint)
        }
        Expandable(note, 4)
    } else if (editable) Column(Modifier.padding(top = 14.dp).fillMaxWidth().dashedBorder(Color(0xFFCFDAD5), 18.dp).clip(shape).clickable(onClick = edit)
        .padding(start = 16.dp, end = 16.dp, top = 13.dp, bottom = 14.dp).testTag("visit-note-add"), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Eyebrow(s("clientCard.note"))
        Text(noteHint(event), color = Faint, fontSize = 13.5.sp)
        Text(s("visitNote.add"), Modifier.clip(CircleShape).background(Mint).padding(horizontal = 14.dp, vertical = 8.dp), color = DoneText, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
}

/** Future visit: the permanent note about the client and the last completed visit's note. */
@Composable private fun VisitHistory(vm: BookingsViewModel, event: Event, open: (String) -> Unit) {
    val about = vm.aboutClient(event)
    val last = vm.lastNotedVisit(event)
    if (about == null && last == null) return
    Column(Modifier.padding(top = 14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        about?.let {
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color(0xFFFFF7E6)).padding(start = 14.dp, end = 14.dp, top = 11.dp, bottom = 12.dp).testTag("visit-about"),
                verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Rounded.Person, null, Modifier.size(14.dp), tint = Color(0xFFA8691A))
                    Text(s("visitNote.aboutClient"), color = Color(0xFFA8691A), fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
                }
                Text(it, color = Ink, fontSize = 13.5.sp, lineHeight = 19.sp, maxLines = 2, overflow = TextOverflow.Ellipsis)
            }
        }
        last?.let { visit ->
            val day = dayOf(visit.start).format(DateTimeFormatter.ofPattern("d MMM", Locale.forLanguageTag(LocalLanguage.current))).replace(".", "")
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Soft).clickable { open(visit.id) }
                .padding(start = 14.dp, end = 14.dp, top = 11.dp, bottom = 12.dp).testTag("visit-last-time"), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Eyebrow(s("visitNote.lastTime", day))
                    Text(visit.services.joinToString(" + ") { it.name }, color = Secondary, fontSize = 12.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Expandable(visit.note.trim(), 3, 13.5f)
                }
                Text("›", color = Faint, fontSize = 18.sp)
            }
        }
    }
}

/** Writing the note replaces the sheet's content and lifts it above the keyboard. */
@Composable private fun NoteEditor(vm: BookingsViewModel, event: Event, onClose: () -> Unit) {
    val status = event.appointmentStatus()
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val initial = event.note.trim()
    var value by remember(event.id) { mutableStateOf(TextFieldValue(initial, TextRange(initial.length))) }
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    val started = instant(event.start) <= Instant.now() && (status == AppointmentStatus.UPCOMING || status == AppointmentStatus.DONE)
    fun insert(prefix: String) {
        val at = value.selection.end.coerceIn(0, value.text.length)
        val chunk = (if (at > 0 && value.text[at - 1] != '\n') "\n" else "") + prefix + " "
        value = TextFieldValue(value.text.substring(0, at) + chunk + value.text.substring(at), TextRange(at + chunk.length))
    }
    Column(Modifier.fillMaxWidth().imePadding().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 24.dp).testTag("visit-note-editor")) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(event.clientName, color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
                Text(dayOf(event.start).format(DateTimeFormatter.ofPattern("EEEE, d MMMM", locale)).replaceFirstChar { it.titlecase(locale) } + " · " + timeOf(event.start),
                    color = Secondary, fontSize = 12.5.sp)
            }
            AppointmentStatusPill(status, large = true)
        }
        Box(Modifier.padding(top = 18.dp)) { Eyebrow(s("clientCard.note")) }
        BasicTextField(value, { value = it }, Modifier.padding(top = 8.dp).fillMaxWidth().heightIn(min = 104.dp).clip(RoundedCornerShape(14.dp))
            .background(Color(0xFFF6F9F8)).padding(horizontal = 14.dp, vertical = 12.dp).focusRequester(focus).testTag("visit-note-field"),
            textStyle = TextStyle(color = Ink, fontSize = 14.sp, lineHeight = 20.sp), cursorBrush = SolidColor(Green),
            decorationBox = { input -> Box { if (value.text.isEmpty()) Text(noteHint(event), color = Faint, fontSize = 14.sp, lineHeight = 20.sp); input() } })
        if (started) Row(Modifier.padding(top = 10.dp).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            listOf("visitNote.chipFormula", "visitNote.chipProducts", "visitNote.chipLength", "visitNote.chipNext").forEach { key ->
                val label = s(key)
                Text(label, Modifier.clip(CircleShape).border(1.dp, ChipBorder, CircleShape).clickable { insert(label) }.padding(horizontal = 12.dp, vertical = 7.dp).testTag("chip-$key"),
                    color = DoneText, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        Row(Modifier.padding(top = 10.dp), horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
            Icon(Icons.Rounded.Lock, null, Modifier.size(12.dp), tint = Faint)
            Text(s("visitNote.private"), color = Faint, fontSize = 11.5.sp)
        }
        Row(Modifier.padding(top = 16.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SheetAction(s("clientCard.cancel"), Label, Soft, !vm.busy, Modifier.weight(1f), onClick = onClose)
            SheetAction(s("clientCard.save"), Color.White, Green, !vm.busy, Modifier.weight(1f).testTag("visit-note-save")) {
                val removed = value.text.isBlank() && initial.isNotEmpty()
                vm.saveNote(event, value.text, removed, onClose)
            }
        }
    }
}

@Composable private fun Confirmation(text: String, yes: String, enabled: Boolean, onBack: () -> Unit, onYes: () -> Unit) {
    Text(text, Modifier.fillMaxWidth(), color = Label, fontSize = 13.sp, textAlign = TextAlign.Center)
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        SheetAction(s("appointment.back"), Label, Soft, enabled, Modifier.weight(1f), onClick = onBack)
        SheetAction(yes, Color.White, WarningFill, enabled, Modifier.weight(1f).testTag("appointment-confirm"), onClick = onYes)
    }
}

/**
 * "Стоимость": a completed visit's amount can be changed in place with the pencil before the amount,
 * typed in whole tenge and grouped by thousands as on every price field.
 */
@Composable private fun PriceRow(vm: BookingsViewModel, event: Event, status: AppointmentStatus, editable: Boolean) {
    var editing by remember(event.id) { mutableStateOf(false) }
    var draft by remember(event.id) { mutableStateOf("") }
    val focus = remember { FocusRequester() }
    val typed = draft.toLongOrNull()
    fun save(minor: Long?) = vm.saveAmount(event, minor) { editing = false }
    Row(Modifier.fillMaxWidth().padding(vertical = if (editing) 6.dp else 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(s("history.detailPrice"), color = Label, fontSize = 13.5.sp)
        Spacer(Modifier.weight(1f))
        if (editing && editable) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                Row(Modifier.widthIn(max = 150.dp).clip(RoundedCornerShape(10.dp)).background(Color.White).border(1.5.dp, Green, RoundedCornerShape(10.dp))
                    .padding(horizontal = 10.dp, vertical = 7.dp), verticalAlignment = Alignment.CenterVertically) {
                    BasicTextField(draft, { value -> draft = value.filter(Char::isDigit).trimStart('0').take(9).ifEmpty { if (value.any(Char::isDigit)) "0" else "" } },
                        Modifier.weight(1f, fill = false).focusRequester(focus).testTag("visit-amount-field"),
                        textStyle = TextStyle(color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number, imeAction = ImeAction.Done),
                        keyboardActions = KeyboardActions(onDone = { if (typed != null && !vm.busy) save(typed * 100) }),
                        singleLine = true, cursorBrush = SolidColor(Green), visualTransformation = remember { PriceGroupingTransformation() })
                    Text(" ₸", color = Secondary, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                }
                IconButton({ editing = false }, Modifier.size(32.dp).clip(CircleShape).background(Color.White).testTag("visit-amount-cancel")) {
                    Icon(Icons.Rounded.Close, s("appointment.amountCancel"), Modifier.size(16.dp), tint = Label)
                }
                IconButton({ save(typed!! * 100) }, Modifier.size(32.dp).clip(CircleShape).background(if (typed != null) Green else Green.copy(alpha = 0.5f)).testTag("visit-amount-save"),
                    enabled = typed != null && !vm.busy) {
                    Icon(Icons.Rounded.Check, s("appointment.amountSave"), Modifier.size(16.dp), tint = Color.White)
                }
            }
            LaunchedEffect(Unit) { focus.requestFocus() }
        } else Row(verticalAlignment = Alignment.CenterVertically) {
            // The pencil sits right before the amount it changes.
            if (editable) IconButton({ draft = (event.cost / 100).toString(); editing = true }, Modifier.size(32.dp).testTag("visit-amount-edit")) {
                Icon(Icons.Rounded.Edit, s("appointment.amountEdit"), Modifier.size(16.dp), tint = Faint)
            }
            CompositionLocalProvider(LocalTextStyle provides LocalTextStyle.current.copy(fontSize = 13.5.sp, color = Ink)) { PriceValue(event, status) }
        }
    }
    if (editing && editable && event.finalMinor != null) {
        Text(s("appointment.amountReset") + " · " + grouped(event.calculatedCost) + " ₸",
            Modifier.fillMaxWidth().padding(bottom = 10.dp).clickable(enabled = !vm.busy) { save(null) }.testTag("visit-amount-reset"),
            color = Green, fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.End)
    }
}

@Composable private fun PriceValue(event: Event, status: AppointmentStatus) {
    val discount = event.discount
    val strike = if (status.off) TextDecoration.LineThrough else TextDecoration.None
    if (event.finalMinor != null) Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        if (event.calculatedCost != event.cost) Text(grouped(event.calculatedCost) + " ₸", color = Faint, fontSize = 12.5.sp, textDecoration = TextDecoration.LineThrough)
        Text(grouped(event.cost) + " ₸", Modifier.testTag("visit-amount"), fontWeight = FontWeight.Bold)
        Text(s("appointment.amountChanged"), color = Faint, fontSize = 12.sp, fontWeight = FontWeight.Medium)
    } else if (discount != null) Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(2.dp)) {
        Text(grouped(event.fullCost) + " ₸", color = Faint, fontSize = 12.5.sp, textDecoration = TextDecoration.LineThrough)
        Text(grouped(event.cost) + " ₸", fontWeight = FontWeight.Bold, textDecoration = strike)
        Row(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.testTag("detail-discount")) {
            PriceTagIcon()
            Text(s("discount.detail", "−" + grouped(discount.amountMinor) + " ₸", when (discount.source) {
                "personal" -> s("discount.sourcePersonal"); "promotion" -> s("discount.sourcePromotion", discount.label ?: ""); else -> s("discount.sourceCustom")
            }),
                color = DiscountText, fontSize = 12.sp, fontWeight = FontWeight.Medium)
        }
    } else Text(grouped(event.cost) + " ₸", fontWeight = FontWeight.Bold, textDecoration = strike)
}

@Composable private fun DetailRow(title: String, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Label, fontSize = 13.5.sp)
        Spacer(Modifier.weight(1f))
        CompositionLocalProvider(LocalTextStyle provides LocalTextStyle.current.copy(fontSize = 13.5.sp, color = Ink)) { value() }
    }
}

/** A full-width sheet button; [icon] is a drawable tinted with the text colour before the label. */
@Composable private fun SheetAction(label: String, foreground: Color, background: Color, enabled: Boolean, modifier: Modifier = Modifier, icon: Int? = null, onClick: () -> Unit) {
    Row(modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = 15.dp),
        horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalAlignment = Alignment.CenterVertically) {
        icon?.let { Icon(painterResource(it), null, Modifier.size(18.dp), tint = foreground) }
        Text(label, color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
}
