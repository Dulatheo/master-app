@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android

import androidx.compose.foundation.border

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.positionInParent
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.togetherWith
import androidx.compose.animation.core.tween
import androidx.compose.material.icons.rounded.*
import androidx.compose.material.icons.automirrored.rounded.ArrowBack
import androidx.compose.ui.platform.testTag
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.*
import java.time.format.DateTimeFormatter
import java.util.Locale

@Composable fun ScheduleScreen(state: AppState) {
    val day = state.scheduleDay
    var expanded by rememberSaveable(state.timeline) { mutableStateOf(false) }
    var close by remember { mutableStateOf(false) }
    var breakAt by remember { mutableStateOf<String?>(null) }
    var detail by remember { mutableStateOf<String?>(null) }
    val w = state.workspace!!
    val closed = day in w.closedDays
    val events = w.events.filter { it.active && dayOf(it.start).toString() == day }.sortedBy { it.start }
    // The list also shows cancelled visits (dashed, struck through); the timeline keeps only occupied time.
    val listEvents = w.events.filter { (it.active || it.kind == "booking") && dayOf(it.start).toString() == day }.sortedBy { it.start }
    BackHandler(state.timeline && !expanded) { expanded = true }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("schedule.title"), leading = {
            if (state.timeline && !expanded) ToolbarAction(Icons.AutoMirrored.Rounded.ArrowBack, s("android.months")) { expanded = true }
        }, trailing = {
            if (state.timeline) ToolbarAction(Icons.Rounded.Add, s("schedule.addAppointment"), !state.busy && !closed) {
                // The next free hour from 12:00 on the selected day (opens the day first).
                expanded = false
                state.firstFreeTimelineStart(day)?.let { state.openTimelineDraft(day, it) }
            }
            else ToolbarAction(if (expanded) Icons.Rounded.KeyboardArrowUp else Icons.Rounded.CalendarMonth, s(if (expanded) "android.collapseCalendar" else "android.expandCalendar")) { expanded = !expanded }
        })
        SingleChoiceSegmentedButtonRow(Modifier.padding(horizontal = 16.dp, vertical = 8.dp).fillMaxWidth()) {
            listOf("schedule.listMode", "schedule.calendarMode").forEachIndexed { index, label ->
                SegmentedButton(selected = state.timeline == (index == 1), onClick = { state.chooseTimeline(index == 1) },
                    shape = SegmentedButtonDefaults.itemShape(index, 2)) { Text(s(label)) }
            }
        }
        if (!state.timeline) {
            if (expanded) MonthsCalendar(day, w.events, { state.scheduleDay = it; expanded = false }, Modifier.fillMaxWidth().height(340.dp), compact = true)
            else WeekPager(day, { state.scheduleDay = it })
            Refreshable(state, Modifier.weight(1f)) {
                val listState = androidx.compose.foundation.lazy.rememberLazyListState()
                LaunchedEffect(state.timelineHighlight, day) {
                    val index = listEvents.indexOfFirst { it.id == state.timelineHighlight }
                    if (index >= 0) listState.animateScrollToItem(index + 1 + if (closed) 1 else 0)
                }
                androidx.compose.foundation.lazy.LazyColumn(Modifier.fillMaxSize(), state = listState, contentPadding = PaddingValues(horizontal = 16.dp, vertical = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    item { Text(dateLabel(day, LocalLanguage.current), fontWeight = FontWeight.SemiBold) }
                    if (closed) item { Hint(s("schedule.dayClosedNotice")) }
                    if (listEvents.isEmpty()) item { CardBlock { Heading(s("schedule.noAppointmentsTitle")); Hint(s("schedule.noAppointmentsSubtitle")) } }
                    items(listEvents.size, key = { listEvents[it].id }) { index ->
                        val event = listEvents[index]
                        val glow by androidx.compose.animation.core.animateFloatAsState(if (state.timelineHighlight == event.id) 1f else 0f, label = "new-appointment")
                        Box(Modifier.border(2.dp, Green.copy(alpha = glow), androidx.compose.foundation.shape.RoundedCornerShape(14.dp))) {
                            AppointmentRow(event) { if (event.kind == "booking") detail = event.id }
                        }
                    }
                    item { TextButton({ if (closed) state.mutate({ it.closeDay(day, false) }) else close = true }, enabled = !state.busy) { Text(s(if (closed) "schedule.reopenDayButton" else "schedule.closeDayButton")) } }
                }
            }
            Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                CompactAction(s("schedule.addAppointment"), Modifier.weight(1f), true, !closed && !state.busy) { state.openBooking(day = day) }
                CompactAction(s("schedule.addBreak"), Modifier.weight(1f), enabled = !closed && !state.busy) { breakAt = LocalDate.parse(day).let { date -> startAt(date, w.master.profile.hours.startOn(date.dayOfWeek.value - 1)) } }
            }
        } else {
            Box(Modifier.weight(1f)) {
                AnimatedContent(expanded, label = "calendar-to-week", transitionSpec = {
                    (if (!targetState) slideInVertically(tween(300)) { it / 3 } + fadeIn(tween(220)) else fadeIn(tween(220))) togetherWith fadeOut(tween(120))
                }) { months ->
                    if (months) MonthsCalendar(day, w.events, { state.scheduleDay = it; expanded = false }, Modifier.fillMaxSize())
                    else Column(Modifier.fillMaxSize()) {
                        Surface(color = Color.White) { WeekPager(day, { state.scheduleDay = it }) }
                        val timelineScroll = rememberScrollState()
                        val density = androidx.compose.ui.platform.LocalDensity.current
                        var timelineTop by remember { mutableIntStateOf(0) }
                        // Keep the ghost above the sheet, and bring a new block into view.
                        val focusMinute = state.timelineDraft?.takeIf { it.day == day }?.start
                            ?: state.timelineHighlight?.let { id -> w.events.find { it.id == id } }?.let { java.time.ZonedDateTime.ofInstant(instant(it.start), masterZone).let { z -> z.hour * 60 + z.minute } }
                        LaunchedEffect(focusMinute, state.timelineDraft?.open) {
                            val minute = focusMinute ?: return@LaunchedEffect
                            val open = timelineOpenMinute(w, day) ?: return@LaunchedEffect
                            val y = timelineTop + with(density) { ((minute - open - 15).coerceAtLeast(0) * 1.3f).dp.toPx() }.toInt()
                            timelineScroll.animateScrollTo(y)
                        }
                        Column(Modifier.fillMaxSize().verticalScroll(timelineScroll).padding(horizontal = 20.dp).padding(bottom = 64.dp).testTag("day-timeline"), verticalArrangement = Arrangement.spacedBy(14.dp)) {
                            Text(dateLabel(day, LocalLanguage.current), Modifier.fillMaxWidth().padding(top = 14.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontWeight = FontWeight.SemiBold)
                            if (closed) Hint(s("schedule.dayClosedNotice"))
                            Box(Modifier.onGloballyPositioned { timelineTop = it.positionInParent().y.toInt() }) {
                                DayTimeline(day, w, { start -> state.openTimelineDraft(day, minuteOfDay(start)) }, { detail = it.id },
                                    ghost = state.timelineDraft?.takeIf { it.day == day }, highlight = state.timelineHighlight)
                            }
                            val h = w.master.profile.hours
                            val date = LocalDate.parse(day); val weekday = date.dayOfWeek.value - 1
                            val spans = w.master.profile.intervalsOn(date)
                            val open = if (w.master.profile.workIntervals != null) spans.minOfOrNull { it.start } else h.startOn(weekday)
                            val closing = if (w.master.profile.workIntervals != null) spans.maxOfOrNull { it.end } else h.endOn(weekday)
                            events.filter { open == null || closing == null || instant(it.start) < instant(startAt(date, open)) || instant(it.end) > instant(startAt(date, closing)) }.forEach { EventCard(it, state) }
                            TextButton({ if (closed) state.mutate({ it.closeDay(day, false) }) else close = true }, enabled = !state.busy) { Text(s(if (closed) "schedule.reopenDayButton" else "schedule.closeDayButton")) }
                        }
                    }
                }
                CompactAction(s("calendarPicker.today"), Modifier.align(Alignment.BottomStart).padding(start = 20.dp, bottom = 8.dp).width(180.dp).testTag("schedule-today"), filled = true) { state.scheduleDay = today().toString(); expanded = false }
            }
        }
    }
    if (close) Confirm(s("schedule.closeDayConfirmTitle"), s("android.closeDay"), s("schedule.closeDayButton"), { close = false }) { close = false; state.mutate({ it.closeDay(day, true) }) }
    breakAt?.let { start -> BreakDialog(state, day, start) { breakAt = null } }
    detail?.let { id -> w.events.find { it.id == id }?.let { event ->
        // Bookings open the same details sheet as the list; breaks keep the short dialog.
        if (event.kind == "booking") AppointmentSheet(state, event) { detail = null }
        else AlertDialog(onDismissRequest = { detail = null }, text = { EventCard(event, state) }, confirmButton = { TextButton({ detail = null }) { Text(s("registration.done")) } })
    } }
}
/** Grey for breaks, as on iOS. */
private val BreakFill = Color(0xFFECEEEA)
private val BreakStripe = Color(0xFFB9C0C5)
fun minuteOfDay(value: String): Int = java.time.ZonedDateTime.ofInstant(instant(value), masterZone).let { it.hour * 60 + it.minute }
/** First minute shown on the day's timeline. */
fun timelineOpenMinute(w: Workspace, day: String): Int? {
    val date = LocalDate.parse(day)
    return w.master.profile.intervalsOn(date).minOfOrNull { it.start } ?: w.master.profile.hours.startOn(date.dayOfWeek.value - 1)
}
@Composable fun DayTimeline(day: String, w: Workspace, onFree: (String) -> Unit, onEvent: (Event) -> Unit,
    ghost: TimelineDraft? = null, highlight: String? = null) {
    val h = w.master.profile.hours
    val date = LocalDate.parse(day)
    val spans = w.master.profile.intervalsOn(date)
    if (w.master.profile.workIntervals != null && spans.isEmpty()) { Hint(s("places.noInterval")); return }
    spans.distinctBy { it.workplaceId }.forEach { interval ->
        val place = w.master.profile.workplaces.orEmpty().find { it.id == interval.workplaceId }
        Hint("${s("registration.address")}: ${place?.label.orEmpty()}")
    }
    val open = w.master.profile.intervalsOn(date).minOfOrNull { it.start } ?: h.startOn(date.dayOfWeek.value - 1)
    val close = w.master.profile.intervalsOn(date).maxOfOrNull { it.end } ?: h.endOn(date.dayOfWeek.value - 1)
    val workStart = instant(startAt(date, open))
    val workEnd = instant(startAt(date, close))
    val events = w.events.filter { it.active && instant(it.start) < workEnd && instant(it.end) > workStart }
    val lanes = timelineLanes(events)
    val pxPerMinute = 1.3f
    val height = ((close - open) * pxPerMinute).dp
    val now = remember { Instant.now() }
    BoxWithConstraints(Modifier.fillMaxWidth().height(height).background(Soft, RoundedCornerShape(18.dp))) {
        val usable = maxWidth - 57.dp
        for (minute in open until close step 15) {
            val start = startAt(date, minute)
            val busy = events.any { instant(start) >= instant(it.start) && instant(start) < instant(it.end) }
            fun isBreak(m: Int) = if (w.master.profile.workIntervals != null) w.master.profile.intervalsOn(date).none { m >= it.start && m < it.end } else m >= h.breakStart && m < h.breakEnd
            val regular = isBreak(minute)
            val available = !busy && !regular && day !in w.closedDays && (w.master.profile.workIntervals != null || date.dayOfWeek.value - 1 in h.weekdays) && instant(start) > Instant.now()
            Row(Modifier.fillMaxWidth().offset(y = ((minute - open) * pxPerMinute).dp).height((15 * pxPerMinute).dp).clickable(enabled = available) { onFree(start) }) {
                Text(if ((minute - open) % 60 == 0) minuteLabel(minute) else "", Modifier.width(55.dp), fontSize = 11.sp, color = Muted)
                Box(Modifier.weight(1f).fillMaxHeight().background(if (regular) BreakFill else Color.Transparent)) {
                    if ((minute - open) % 60 == 0) HorizontalDivider(color = Color(0xFFDDE3E0))
                    // Label the first slot of each regular break.
                    if (regular && (minute == open || !isBreak(minute - 15))) Text(s("schedule.breakLabel"), Modifier.padding(start = 9.dp, top = 3.dp), fontSize = 10.5.sp, color = Muted)
                }
            }
        }
        if (date == today() && now >= workStart && now <= workEnd) {
            val top = Duration.between(workStart, now).toMinutes()
            HorizontalDivider(Modifier.offset(x = 55.dp, y = (top * pxPerMinute).dp).width(usable), color = Green)
        }
        // Dashed "ghost" of the block being created; glides with time and duration changes.
        if (ghost != null && ghost.start < close) {
            val gTop by androidx.compose.animation.core.animateFloatAsState(((maxOf(ghost.start, open) - open) * pxPerMinute), tween(250), label = "ghost-top")
            val gHeight by androidx.compose.animation.core.animateFloatAsState(((minOf(ghost.end, close) - maxOf(ghost.start, open)) * pxPerMinute), tween(250), label = "ghost-h")
            Box(Modifier.offset(x = 57.dp, y = (gTop + 1).dp).width(usable - 2.dp).height((gHeight - 2).coerceAtLeast(12f).dp)
                .clip(RoundedCornerShape(10.dp)).background(Green.copy(alpha = .08f)).dashedBorder(Green, 10.dp)
                .padding(horizontal = 10.dp, vertical = 6.dp).testTag("timeline-ghost")) {
                Text("${minuteLabel(ghost.start)} – ${minuteLabel(ghost.end)}", color = Color(0xFF0B7A58), fontSize = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
        }
        lanes.forEach { lane ->
            val event = lane.event
            val top = Duration.between(workStart, maxOf(workStart, instant(event.start))).toMinutes()
            val duration = Duration.between(maxOf(workStart, instant(event.start)), minOf(workEnd, instant(event.end))).toMinutes()
            val glow by androidx.compose.animation.core.animateFloatAsState(if (event.id == highlight) 1f else 0f,
                androidx.compose.animation.core.tween(if (event.id == highlight) 450 else 700), label = "glow")
            Surface(Modifier.offset(x = 55.dp + usable * lane.index / lane.count, y = (top * pxPerMinute).dp)
                .width(usable / lane.count - 3.dp).height((duration * pxPerMinute).dp)
                // About 2.6 s after creation: a green ring and glow, slightly enlarged.
                .graphicsLayer { scaleX = 1f + .015f * glow; scaleY = 1f + .015f * glow }
                .shadow((14 * glow).dp, RoundedCornerShape(6.dp), ambientColor = Green.copy(alpha = .28f * glow), spotColor = Green.copy(alpha = .28f * glow))
                .border((3 * glow).dp, Green.copy(alpha = .45f * glow), RoundedCornerShape(6.dp))
                .clickable { onEvent(event) },
                color = if (event.kind == "break") BreakFill else serviceTint(event.services.firstOrNull()).copy(alpha = 0.12f), shape = RoundedCornerShape(6.dp)) {
                // Service stripe on the left, name over "10:15 – 10:45 · Service" (one line for 15-minute blocks), as on iOS.
                val tint = if (event.kind == "break") Muted else serviceTint(event.services.firstOrNull())
                val stripe = if (event.kind == "break") BreakStripe else tint
                val title = if (event.kind == "break") s("schedule.breakLabel") else (if (event.status == "pending") s("bookingPage.pending") + " · " else "") + event.clientName
                val details = "${timeOf(event.start)} – ${timeOf(event.end)}" + if (event.kind == "break") "" else " · " + event.services.joinToString { it.name }
                Box(Modifier.fillMaxSize()) {
                if (glow > 0f) Text(s("timeline.newBadge"), Modifier.align(Alignment.TopEnd).padding(5.dp).graphicsLayer { alpha = glow }
                    .clip(RoundedCornerShape(50)).background(Green).padding(horizontal = 8.dp, vertical = 2.dp),
                    color = Color.White, fontSize = 10.5.sp, fontWeight = FontWeight.Bold)
                Row(Modifier.fillMaxSize()) {
                    Box(Modifier.width(3.dp).fillMaxHeight().background(stripe))
                    if (duration * pxPerMinute >= 30) Column(Modifier.padding(start = 6.dp, end = 4.dp, top = 3.dp), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(title, color = tint, fontSize = 12.sp, lineHeight = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(details, color = tint, fontSize = 10.5.sp, lineHeight = 13.sp, maxLines = if (duration * pxPerMinute >= 52) 2 else 1, overflow = TextOverflow.Ellipsis)
                    } else Text(title + "  " + details, Modifier.align(Alignment.CenterVertically).padding(start = 6.dp, end = 4.dp), color = tint,
                        fontSize = 10.5.sp, lineHeight = 12.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                }
            }
        }
    }
}
@Composable fun BreakDialog(state: AppState, day: String, initial: String, dismiss: () -> Unit) {
    var duration by rememberSaveable { mutableStateOf("30") }
    var start by rememberSaveable { mutableStateOf(initial) }
    val slots = breakSlots(state.workspace!!, LocalDate.parse(day), duration.toIntOrNull() ?: 0)
    AlertDialog(onDismissRequest = { if (!state.busy) dismiss() }, title = { Text(s("schedule.addBreakTitle")) }, text = {
        Column(Modifier.heightIn(max = 420.dp).verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Field(s("registration.minutes"), duration, { duration = it }, androidx.compose.ui.text.input.KeyboardType.Number, maxLength = 3)
            if (slots.isEmpty()) Hint(s("schedule.noFreeTimeForBreak"))
            slots.chunked(3).forEach { row -> Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) { row.forEach { slot -> FilterChip(instant(slot) == instant(start), { start = slot }, { Text(timeOf(slot)) }) } } }
        }
    }, confirmButton = { TextButton({ state.mutate({ it.createBreak(start, duration.toInt()) }, dismiss) }, enabled = !state.busy && slots.any { instant(it) == instant(start) }) { Text(s("registration.add")) } }, dismissButton = { TextButton(dismiss, enabled = !state.busy) { Text(s("registration.cancel")) } })
}
