@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class, androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Close
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material.icons.rounded.PersonOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

// Quick create on the calendar timeline (design "Schedule Calendar"): a bottom sheet
// over a dimmed screen with a dashed "ghost" of the future block on the timeline.

/** Sheet state; [day] stays fixed while the sheet is open. */
data class TimelineDraft(
    val day: String, val start: Int, val minutes: Int = 60,
    val client: Client? = null, val clientIsNew: Boolean = false,
    val serviceId: String? = null, val open: String? = null,
) { val end: Int get() = start + minutes }

private val Field = Color(0xFFF2F6F4)
private val Label = Color(0xFF5B646D)
private val Faint = Color(0xFF9AA2AA)
private val Dashed = Color(0xFFC9D3CE)
private val MintSoft = Color(0xFFEEF6F3)
private val ConflictText = Color(0xFFB0532F)
private val ConflictTint = Color(0xFFFBEAE3)
private val Durations = listOf(15, 30, 45, 60, 90, 120, 180)

private fun Profile.workRange(date: LocalDate): IntRange? {
    val spans = intervalsOn(date)
    if (workIntervals != null) return if (spans.isEmpty()) null else spans.minOf { it.start } until spans.maxOf { it.end }
    val weekday = date.dayOfWeek.value - 1
    return if (weekday in hours.weekdays) hours.startOn(weekday) until hours.endOn(weekday) else null
}

/** Regular breaks: gaps between work intervals, or the classic lunch break. */
private fun Profile.regularBreaks(date: LocalDate): List<IntRange> {
    if (workIntervals != null) {
        val spans = intervalsOn(date).sortedBy { it.start }
        return spans.zipWithNext().mapNotNull { (a, b) -> if (a.end < b.start) a.end until b.start else null }
    }
    return if (hours.breakEnd > hours.breakStart) listOf(hours.breakStart until hours.breakEnd) else emptyList()
}

private fun minuteOf(value: String): Int = instant(value).atZone(masterZone).let { it.hour * 60 + it.minute }

/** "Асем Есилбаева 10:00–11:45" / "перерыв 14:00–15:00" for everything overlapping start..end. */
fun AppState.timelineConflicts(day: String, start: Int, end: Int, breakWord: String): List<String> {
    val w = workspace ?: return emptyList()
    val date = LocalDate.parse(day)
    val result = mutableListOf<String>()
    // TODO(arch): module 7 - read through the Schedule ViewModel.
    bookings.events.filter { it.active && dayOf(it.start) == date }.forEach { e ->
        val s = minuteOf(e.start); val f = s + e.minutes.toInt()
        if (s < end && f > start) result += (if (e.kind == "break") breakWord else e.clientName) + " ${minuteLabel(s)}–${minuteLabel(f)}"
    }
    w.master.profile.regularBreaks(date).filter { it.first < end && it.last + 1 > start }
        .forEach { result += "$breakWord ${minuteLabel(it.first)}–${minuteLabel(it.last + 1)}" }
    return result
}

fun timelineIsPast(day: String, minute: Int): Boolean = instant(startAt(LocalDate.parse(day), minute)) <= Instant.now()

/** Tap on a free spot: start rounded down to 15 minutes, 60 minutes by default (not past closing). */
fun AppState.openTimelineDraft(day: String, start: Int) {
    val end = workspace?.master?.profile?.workRange(LocalDate.parse(day))?.let { it.last + 1 } ?: (start + 60)
    timelineDraft = TimelineDraft(day, start, minutes = (end - start).coerceIn(15, 60))
}

/** "+": the first free hour from 12:00 (not in the past), else the first free 15 minutes. */
fun AppState.firstFreeTimelineStart(day: String): Int? {
    val range = workspace?.master?.profile?.workRange(LocalDate.parse(day)) ?: return null
    val close = range.last + 1
    val candidates = (maxOf(720, range.first) until close step 15) + (range.first until minOf(720, close) step 15)
    fun free(s: Int, length: Int) = s + length <= close && !timelineIsPast(day, s) && timelineConflicts(day, s, s + length, "").isEmpty()
    return candidates.firstOrNull { free(it, 60) } ?: candidates.firstOrNull { free(it, 15) }
}

/** Saves the draft; on success closes the sheet, highlights the block and shows the dark toast. */
fun AppState.createFromTimeline(asBreak: Boolean, title: String, subtitle: String) {
    val draft = timelineDraft ?: return
    val start = startAt(LocalDate.parse(draft.day), draft.start)
    val service = workspace?.master?.profile?.services?.find { it.id == draft.serviceId }
    var createdId: String? = null
    mutate({ api ->
        createdId = if (asBreak) api.createBreak(start, draft.minutes).id else {
            val booked = service!!.copy(minutes = draft.minutes)
            api.createBooking(draft.client!!, listOf(booked), listOf(start), "", true,
                listOf(workspace?.master?.profile?.workplaceAt(start, draft.minutes))).ids.firstOrNull()
        }
    }) {
        timelineDraft = null
        showBanner(title, subtitle, dark = true, action = {
            scheduleDay = draft.day
            createdId?.let { highlightTimeline(it) }
        })
    }
}

@Composable private fun shortDay(day: String, pattern: String): String {
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    val text = LocalDate.parse(day).format(DateTimeFormatter.ofPattern(pattern, locale)).replace(".", "")
    return if (LocalLanguage.current == "en") text else text.lowercase(locale)
}

/** "45 мин", "1 ч", "1 ч 30 мин". */
@Composable private fun longDuration(minutes: Int): String =
    if (minutes < 60) s("common.minutesShort", minutes)
    else s("common.durationHours", minutes / 60) + if (minutes % 60 == 0) "" else " " + s("common.minutesShort", minutes % 60)

/** Dim + sheet over the whole screen (tab bar included). */
@Composable fun TimelineCreateOverlay(state: AppState) {
    val draft = state.timelineDraft
    val dim by animateFloatAsState(if (draft != null) 1f else 0f, tween(250), label = "dim")
    if (dim > 0f) Box(Modifier.fillMaxSize().background(Ink.copy(alpha = .38f * dim))
        .clickable(remember { MutableInteractionSource() }, null, enabled = draft != null && !state.busy) { state.timelineDraft = null })
    BackHandler(draft != null) { if (!state.busy) state.timelineDraft = null }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        AnimatedVisibility(draft != null, enter = slideInVertically(spring(dampingRatio = .86f, stiffness = 380f)) { it },
            exit = slideOutVertically(tween(250)) { it } + fadeOut(tween(200))) {
            // Keep the last draft while the sheet slides away.
            var shown by remember { mutableStateOf(draft) }
            if (draft != null) shown = draft
            shown?.let { TimelineCreateSheet(state, it) }
        }
    }
}

@Composable private fun TimelineCreateSheet(state: AppState, draft: TimelineDraft) {
    var pickingClient by remember { mutableStateOf(false) }
    val profile = state.workspace!!.master.profile
    val date = LocalDate.parse(draft.day)
    val range = profile.workRange(date) ?: (540 until 1260)
    val close = range.last + 1
    val service = profile.services.find { it.id == draft.serviceId }
    val breakWord = s("timeline.conflictBreak")
    val conflicts = state.timelineConflicts(draft.day, draft.start, draft.end, breakWord)
    val canSave = conflicts.isEmpty() && !state.busy && !timelineIsPast(draft.day, draft.start)
    fun update(change: (TimelineDraft) -> TimelineDraft) { state.timelineDraft?.let { state.timelineDraft = change(it) } }
    val rangeText = "${minuteLabel(draft.start)} – ${minuteLabel(draft.end)}"
    val whenText = "${shortDay(draft.day, "EE d MMM")}, $rangeText"
    val breakTitle = "banner.breakAdded"; val apptTitle = "banner.appointmentAdded"

    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)).background(Color.White)
        .clickable(remember { MutableInteractionSource() }, null) {}
        .navigationBarsPadding().padding(start = 20.dp, end = 20.dp, top = 10.dp, bottom = 12.dp)
        .verticalScroll(rememberScrollState()).testTag("timeline-sheet"),
        verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Box(Modifier.align(Alignment.CenterHorizontally).padding(bottom = 2.dp).size(38.dp, 5.dp).clip(CircleShape).background(Color(0xFFDFE5E2)))
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(s(if (draft.client == null) "timeline.newTitle" else "timeline.newAppointmentTitle"), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)
                Text(shortDay(draft.day, "EE, d MMMM"), color = Faint, fontSize = 13.sp)
            }
            Box(Modifier.size(30.dp).clip(CircleShape).background(Field).clickable(enabled = !state.busy) { state.timelineDraft = null }.testTag("timeline-close"), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Close, s("registration.cancel"), Modifier.size(16.dp), tint = Label)
            }
        }
        // Time
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(Field).padding(horizontal = 14.dp, vertical = 2.dp)) {
            val open = draft.open == "time"
            Row(Modifier.fillMaxWidth().clickable { update { it.copy(open = if (open) null else "time") } }.padding(vertical = 12.dp).testTag("timeline-time"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Text(s("timeline.time"), color = Label, fontSize = 14.sp)
                Spacer(Modifier.weight(1f))
                val tint = if (open) Green else Ink
                Text("$rangeText · ${longDuration(draft.minutes)}", color = tint, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(18.dp).rotate(if (open) 180f else 0f), tint = tint)
            }
            if (open) Column(Modifier.padding(bottom = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(s("timeline.start"), color = Faint, fontSize = 11.5.sp)
                val starts = (range.first until close step 15).toList()
                val scroll = rememberScrollState()
                val density = LocalDensity.current
                LaunchedEffect(Unit) {
                    val index = starts.indexOf(draft.start).coerceAtLeast(0)
                    scroll.scrollTo(with(density) { (index * 62.dp.toPx() - 120.dp.toPx()).toInt().coerceAtLeast(0) })
                }
                Row(Modifier.fillMaxWidth().horizontalScroll(scroll), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    starts.forEach { minute ->
                        val busy = minute != draft.start && (timelineIsPast(draft.day, minute) || state.timelineConflicts(draft.day, minute, minute + 15, breakWord).isNotEmpty())
                        Chip(minuteLabel(minute), minute == draft.start, busy) { update { it.copy(start = minute, minutes = minOf(it.minutes, maxOf(15, close - minute))) } }
                    }
                }
                Text(s("timeline.duration"), Modifier.padding(top = 2.dp), color = Faint, fontSize = 11.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Durations.forEach { minutes -> Chip(longDuration(minutes), minutes == draft.minutes, false) { update { it.copy(minutes = minutes) } } }
                }
            }
        }
        // Client
        val client = draft.client
        if (client == null) Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).dashedBorder(Dashed, 18.dp).clickable { pickingClient = true }
            .padding(horizontal = 14.dp, vertical = 12.dp).testTag("timeline-client"), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).clip(CircleShape).background(MintSoft), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.PersonOutline, null, Modifier.size(22.dp), tint = Green) }
            Column(Modifier.weight(1f)) {
                Text(s("timeline.client"), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                Text(s("timeline.clientHint"), color = Faint, fontSize = 12.5.sp)
            }
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(18.dp), tint = Faint)
        } else Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(MintSoft).padding(horizontal = 14.dp, vertical = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(40.dp).clip(CircleShape).background(Green), contentAlignment = Alignment.Center) {
                Text(client.name.split(" ").take(2).mapNotNull { it.firstOrNull() }.joinToString("").uppercase(), color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Bold)
            }
            Column(Modifier.weight(1f).clickable { pickingClient = true }) {
                Text(client.name, color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(requestPhone(client.phone), color = Label, fontSize = 12.5.sp, maxLines = 1)
            }
            ClearButton { update { it.copy(client = null, clientIsNew = false, serviceId = null, open = null) } }
        }
        // Service (only after a client)
        if (client != null) {
            val listOpen = draft.open == "services"
            if (service == null) Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(18.dp)).dashedBorder(if (listOpen) Green else Dashed, 18.dp)
                .clickable { update { it.copy(open = if (listOpen) null else "services") } }.padding(horizontal = 14.dp, vertical = 12.dp).testTag("timeline-service"),
                verticalAlignment = Alignment.CenterVertically) {
                Text(s("timeline.chooseService"), Modifier.weight(1f), color = Faint, fontSize = 14.sp)
                Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(18.dp).rotate(if (listOpen) 180f else 0f), tint = Faint)
            } else {
                val tint = serviceTint(service)
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(tint.copy(alpha = .14f)).padding(horizontal = 14.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                    Box(Modifier.size(40.dp).clip(CircleShape).background(Color.White), contentAlignment = Alignment.Center) { Box(Modifier.size(12.dp).clip(CircleShape).background(tint)) }
                    Column(Modifier.weight(1f).clickable { update { it.copy(open = if (listOpen) null else "services") } }) {
                        Text(service.name, color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("${longDuration(service.minutes)} · ${money(service.priceMinor)}", color = Label, fontSize = 12.5.sp, maxLines = 1)
                    }
                    ClearButton { update { it.copy(serviceId = null, open = "services") } }
                }
            }
            if (listOpen) Column(Modifier.fillMaxWidth().offset(y = (-6).dp).heightIn(max = 196.dp).clip(RoundedCornerShape(18.dp)).background(Field)
                .verticalScroll(rememberScrollState()).padding(horizontal = 6.dp, vertical = 4.dp)) {
                profile.services.forEach { item ->
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (item.id == draft.serviceId) Color.White else Color.Transparent)
                        .clickable { update { it.copy(serviceId = item.id, minutes = minOf(item.minutes, close - it.start).coerceAtLeast(15), open = null) } }
                        .padding(horizontal = 8.dp, vertical = 10.dp).testTag("timeline-service-${item.id}"),
                        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(9.dp).clip(CircleShape).background(serviceTint(item)))
                        Text(item.name, Modifier.weight(1f), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("${longDuration(item.minutes)} · ${money(item.priceMinor)}", color = Muted, fontSize = 12.5.sp, maxLines = 1)
                    }
                }
            }
        }
        if (conflicts.isNotEmpty()) Text(s("timeline.conflict", conflicts.joinToString(", ")),
            Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(ConflictTint).padding(horizontal = 12.dp, vertical = 9.dp).testTag("timeline-conflict"),
            color = ConflictText, fontSize = 12.5.sp)
        // Buttons
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            if (client == null) SheetButton(s("timeline.addBreak"), Ink, Field, canSave, Modifier.weight(1f).testTag("timeline-add-break"), dimWhenOff = true) {
                state.createFromTimeline(true, breakTitle, whenText)
            }
            val ready = client != null && service != null && canSave
            val label = s(when { client == null -> "timeline.bookClient"; service == null -> "timeline.chooseService"; else -> "timeline.create" })
            val subtitle = if (client != null && service != null) "${client.name} · ${service.name} · $whenText" else ""
            SheetButton(label, if (ready) Color.White else Color(0xFF5F9A85), if (ready) Green else Color(0xFFCFE9DE), ready, Modifier.weight(1f).testTag("timeline-create")) {
                state.createFromTimeline(false, apptTitle, subtitle)
            }
        }
    }
    if (pickingClient) ModalBottomSheet(onDismissRequest = { pickingClient = false }, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true), containerColor = Soft) {
        Column(Modifier.fillMaxWidth().fillMaxHeight(.88f).imePadding().padding(horizontal = 18.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(s("newAppointment.chooseClientTitle"), Modifier.weight(1f))
                TextButton({ pickingClient = false }) { Text(s("registration.done")) }
            }
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                ClientPickerContent(state) { picked, isNew ->
                    update { it.copy(client = picked, clientIsNew = isNew, serviceId = if (it.client?.id == picked.id) it.serviceId else null,
                        open = if (it.client?.id == picked.id && it.serviceId != null) it.open else "services") }
                    pickingClient = false
                }
                Spacer(Modifier.height(24.dp))
            }
        }
    }
}

@Composable private fun Chip(label: String, selected: Boolean, busy: Boolean, onClick: () -> Unit) {
    Text(label, Modifier.clip(RoundedCornerShape(10.dp)).background(if (selected) Green else Color.White).clickable(onClick = onClick).padding(horizontal = 10.dp, vertical = 7.dp),
        color = if (selected) Color.White else if (busy) Color(0xFFB9C2C9) else Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
        textDecoration = if (busy) TextDecoration.LineThrough else null, maxLines = 1)
}

@Composable private fun ClearButton(onClick: () -> Unit) {
    Box(Modifier.size(28.dp).clip(CircleShape).background(Color.White).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(Icons.Rounded.Close, null, Modifier.size(13.dp), tint = Label)
    }
}

@Composable private fun SheetButton(label: String, foreground: Color, background: Color, enabled: Boolean, modifier: Modifier, dimWhenOff: Boolean = false, onClick: () -> Unit) {
    Text(label, modifier.clip(RoundedCornerShape(16.dp)).background(background).clickable(enabled = enabled, onClick = onClick)
        .then(if (dimWhenOff && !enabled) Modifier.background(Color.White.copy(alpha = .55f)) else Modifier).padding(vertical = 15.dp),
        color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 1)
}
