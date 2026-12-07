@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android.features.schedule

import kz.masterapp.android.*
import androidx.compose.foundation.shape.CircleShape
import kz.masterapp.android.features.registration.profileViewModel
import kz.masterapp.android.shared.TimelineDraft
import kz.masterapp.android.shared.minuteOf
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
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.foundation.clickable
import androidx.compose.ui.draw.clip
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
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
import java.time.temporal.ChronoUnit
import java.util.Locale
import kotlinx.coroutines.flow.distinctUntilChanged

@Composable fun ScheduleScreen(dependencies: AppDependencies) {
    val vm = scheduleViewModel(dependencies)
    val day = vm.scheduleDay
    LaunchedEffect(day) { vm.selectDay(day) }
    LaunchedEffect(Unit) { vm.appear() }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var close by remember { mutableStateOf(false) }
    var detail by remember { mutableStateOf<String?>(null) }
    val profile = vm.profile!!
    val closed = vm.isClosed(day)
    BackHandler(!expanded) { expanded = true }
    Column(Modifier.fillMaxSize()) {
        ScreenHeader(s("schedule.title"), leading = {
            // Timeline shown: open the months. Months shown: fold back to the selected day's week.
            if (!expanded) ToolbarAction(Icons.Rounded.CalendarMonth, s("android.months")) { expanded = true }
            else ToolbarAction(Icons.Rounded.UnfoldLess, s("schedule.week")) { expanded = false }
        }, trailing = {
            ToolbarAction(Icons.Rounded.Add, s("schedule.addAppointment"), !vm.busy && !closed) {
                // The next free hour from 12:00 on the selected day (opens the day first).
                expanded = false
                vm.firstFreeStart(day)?.let { vm.openDraft(day, it) }
            }
        })
            Box(Modifier.weight(1f)) {
                AnimatedContent(expanded, label = "calendar-to-week", transitionSpec = {
                    (if (!targetState) slideInVertically(tween(300)) { it / 3 } + fadeIn(tween(220)) else fadeIn(tween(220))) togetherWith fadeOut(tween(120))
                }) { months ->
                    if (months) MonthsCalendar(day, vm.rows, { vm.scheduleDay = it; expanded = false }, Modifier.fillMaxSize(), marked = vm.markedDays.mapNotNull { runCatching { java.time.LocalDate.parse(it) }.getOrNull() }.toSet())
                    else Column(Modifier.fillMaxSize()) {
                        Surface(color = Color.White) { WeekPager(day, { vm.scheduleDay = it }) }
                        TimelineDayPager(dependencies, vm, profile, onEvent = { detail = it }) { close = true }
                    }
                }
                CompactAction(s("calendarPicker.today"), Modifier.align(Alignment.BottomStart).padding(start = 20.dp, bottom = 8.dp).width(180.dp).testTag("schedule-today"), filled = true) { vm.scheduleDay = today().toString(); expanded = false }
            }
    }
    if (close) Confirm(s("schedule.closeDayConfirmTitle"), s("android.closeDay"), s("schedule.closeDayButton"), { close = false }) { close = false; vm.closeDay(day) }
    detail?.let { id -> vm.event(id)?.let { event ->
        // Bookings open the details sheet; breaks keep the short dialog.
        if (event.kind == "booking") AppointmentSheet(dependencies, event) { detail = null }
        else AlertDialog(onDismissRequest = { detail = null }, text = { EventCard(event, dependencies) }, confirmButton = { TextButton({ detail = null }) { Text(s("registration.done")) } })
    } }
}
/** Horizontal day paging. A sideways drag opens the previous or next day; the hours still scroll vertically. */
@Composable private fun TimelineDayPager(dependencies: AppDependencies, vm: ScheduleViewModel, profile: Profile, onEvent: (String) -> Unit, onClose: () -> Unit) {
    val day = vm.scheduleDay
    val anchor = remember { today() }
    val center = 2600
    fun pageFor(value: String) = (center + ChronoUnit.DAYS.between(anchor, LocalDate.parse(value)).toInt()).coerceIn(0, 5200)
    val pager = rememberPagerState(initialPage = pageFor(day)) { 5201 }
    val current by rememberUpdatedState(day)
    val previousDay = s("schedule.previousDay")
    val nextDay = s("schedule.nextDay")
    LaunchedEffect(day) {
        val page = pageFor(day)
        if (!pager.isScrollInProgress && pager.currentPage != page) pager.scrollToPage(page)
    }
    LaunchedEffect(pager) {
        var moved = false
        snapshotFlow { pager.isScrollInProgress }.distinctUntilChanged().collect { scrolling ->
            if (scrolling) moved = true
            else if (moved) {
                val next = anchor.plusDays((pager.settledPage - center).toLong()).toString()
                if (next != current) vm.scheduleDay = next
                moved = false
            }
        }
    }
    HorizontalPager(
        pager,
        Modifier.fillMaxSize().testTag("timeline-day-pager").semantics {
            customActions = listOf(
                CustomAccessibilityAction(previousDay) {
                    vm.scheduleDay = LocalDate.parse(vm.scheduleDay).minusDays(1).toString(); true
                },
                CustomAccessibilityAction(nextDay) {
                    vm.scheduleDay = LocalDate.parse(vm.scheduleDay).plusDays(1).toString(); true
                },
            )
        },
        beyondViewportPageCount = 1,
        userScrollEnabled = vm.draft == null,
    ) { page ->
        val pageDay = anchor.plusDays((page - center).toLong()).toString()
        TimelineDayColumn(dependencies, vm, profile, pageDay, pageDay == day, onEvent, onClose)
    }
}

@Composable private fun TimelineDayColumn(dependencies: AppDependencies, vm: ScheduleViewModel, profile: Profile, day: String, selected: Boolean, onEvent: (String) -> Unit, onClose: () -> Unit) {
    val closed = vm.isClosed(day)
    val events = vm.dayRows(day)
    val timelineScroll = rememberScrollState()
    val density = androidx.compose.ui.platform.LocalDensity.current
    var timelineTop by remember { mutableIntStateOf(0) }
    val focusMinute = vm.draft?.takeIf { it.day == day }?.start
        ?: vm.timelineHighlight?.let { id -> vm.event(id) }?.let { minuteOf(it.start) }
    LaunchedEffect(selected, focusMinute, vm.draft?.open) {
        if (!selected) return@LaunchedEffect
        val minute = focusMinute ?: return@LaunchedEffect
        val open = timelineOpenMinute(profile, day) ?: return@LaunchedEffect
        val y = timelineTop + with(density) { ((minute - open - 15).coerceAtLeast(0) * 1.3f).dp.toPx() }.toInt()
        timelineScroll.animateScrollTo(y)
    }
    Column(
        Modifier.fillMaxSize().verticalScroll(timelineScroll).padding(horizontal = 20.dp).padding(bottom = 64.dp)
            .then(if (selected) Modifier.testTag("day-timeline") else Modifier),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        Text(dateLabel(day, LocalLanguage.current), Modifier.fillMaxWidth().padding(top = 14.dp), textAlign = androidx.compose.ui.text.style.TextAlign.Center, fontWeight = FontWeight.SemiBold)
        if (!vm.hasLoadedDay(day) && vm.dayLoadFailed != day) {
            Box(Modifier.fillMaxWidth().height(240.dp).testTag("schedule-day-loading"), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = Green)
            }
            return@Column
        }
        if (closed) Hint(s("schedule.dayClosedNotice"))
        else if (isDayOff(profile, day)) Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Hint(s("schedule.dayOffNotice"))
            WorkScheduleButton(dependencies)
        }
        Box(Modifier.onGloballyPositioned { timelineTop = it.positionInParent().y.toInt() }) {
            DayTimeline(day, profile, closed, vm.rows, { start -> vm.openDraft(day, minuteOf(start)) }, { onEvent(it.id) },
                ghost = vm.draft?.takeIf { it.day == day }, highlight = vm.timelineHighlight)
        }
        val h = profile.hours
        val date = LocalDate.parse(day); val weekday = date.dayOfWeek.value - 1
        val spans = profile.intervalsOn(date)
        val open = if (profile.workIntervals != null) spans.minOfOrNull { it.start } else h.startOn(weekday)
        val closing = if (profile.workIntervals != null) spans.maxOfOrNull { it.end } else h.endOn(weekday)
        events.filter { open == null || closing == null || instant(it.start) < instant(startAt(date, open)) || instant(it.end) > instant(startAt(date, closing)) }.forEach { EventCard(it, dependencies) }
        TextButton({
            if (closed) vm.reopenDay(day) else if (selected) onClose()
        }, enabled = !vm.busy && (closed || selected)) { Text(s(if (closed) "schedule.reopenDayButton" else "schedule.closeDayButton")) }
    }
}

/** Grey for breaks, as on iOS. */
private val BreakFill = Color(0xFFECEEEA)
private val BreakStripe = Color(0xFFB9C0C5)
/** A day off by the work schedule (not a day the master closed by hand). */
fun isDayOff(profile: Profile, day: String): Boolean {
    val date = LocalDate.parse(day)
    return if (profile.workIntervals != null) profile.intervalsOn(date).isEmpty()
    else date.dayOfWeek.value - 1 !in profile.hours.weekdays
}
/** Opens the same "Work schedule" editor as More, for day-off notices on Home and Schedule. */
@Composable fun WorkScheduleButton(dependencies: AppDependencies) {
    val profile = profileViewModel(dependencies)
    Text(s("schedule.openWorkSchedule"), Modifier.clip(CircleShape).background(Mint)
        .clickable(enabled = !dependencies.session.busy) { profile.openProfile(3) }
        .padding(horizontal = 16.dp, vertical = 10.dp).testTag("open-work-schedule"),
        color = Color(0xFF0B7A58), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
}
/** First minute shown on the day's timeline. */
fun timelineOpenMinute(profile: Profile, day: String): Int? {
    val date = LocalDate.parse(day)
    return profile.intervalsOn(date).minOfOrNull { it.start } ?: profile.hours.startOn(date.dayOfWeek.value - 1)
}
@Composable fun DayTimeline(day: String, profile: Profile, closed: Boolean, bookings: List<Event>, onFree: (String) -> Unit, onEvent: (Event) -> Unit,
    ghost: TimelineDraft? = null, highlight: String? = null) {
    val h = profile.hours
    val date = LocalDate.parse(day)
    val spans = profile.intervalsOn(date)
    if (profile.workIntervals != null && spans.isEmpty()) { Hint(s("places.noInterval")); return }
    spans.distinctBy { it.workplaceId }.forEach { interval ->
        val place = profile.workplaces.orEmpty().find { it.id == interval.workplaceId }
        Hint("${s("registration.address")}: ${place?.label.orEmpty()}")
    }
    val open = profile.intervalsOn(date).minOfOrNull { it.start } ?: h.startOn(date.dayOfWeek.value - 1)
    val close = profile.intervalsOn(date).maxOfOrNull { it.end } ?: h.endOn(date.dayOfWeek.value - 1)
    val workStart = instant(startAt(date, open))
    val workEnd = instant(startAt(date, close))
    val events = bookings.filter { it.active && instant(it.start) < workEnd && instant(it.end) > workStart }
    val lanes = timelineLanes(events)
    val pxPerMinute = 1.3f
    val height = ((close - open) * pxPerMinute).dp
    val now = remember { Instant.now() }
    BoxWithConstraints(Modifier.fillMaxWidth().height(height).background(Soft, RoundedCornerShape(18.dp))) {
        val usable = maxWidth - 57.dp
        for (minute in open until close step 15) {
            val start = startAt(date, minute)
            val busy = events.any { instant(start) >= instant(it.start) && instant(start) < instant(it.end) }
            fun isBreak(m: Int) = if (profile.workIntervals != null) profile.intervalsOn(date).none { m >= it.start && m < it.end } else m >= h.breakStart && m < h.breakEnd
            val regular = isBreak(minute)
            val available = !busy && !regular && !closed && (profile.workIntervals != null || date.dayOfWeek.value - 1 in h.weekdays) && instant(start) > Instant.now()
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
