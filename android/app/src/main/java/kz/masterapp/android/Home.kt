@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package kz.masterapp.android

import androidx.compose.material3.Icon
import androidx.compose.material.icons.automirrored.rounded.Notes
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.animateDpAsState
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kz.masterapp.android.features.notifications.NotificationsViewModel
import kz.masterapp.android.features.notifications.notificationsViewModel
import kz.masterapp.android.features.schedule.ScheduleViewModel
import kz.masterapp.android.features.schedule.scheduleViewModel
import kz.masterapp.android.features.schedule.isDayOff
import kz.masterapp.android.features.schedule.WorkScheduleButton
import kz.masterapp.android.shared.minuteOf
import kz.masterapp.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZonedDateTime
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

// Home (design "Главная"): no top bar, so the calendar starts right under the
// status bar. Below it: booking requests, the selected day's title with its count
// and total, and that day's appointments -- the only scrolling part. Finished
// visits turn grey; the list opens on the visit in progress or the next one.

private val Faint = Color(0xFF9AA2AA)
private val ArrowFill = Color(0xFFEEF6F3)
private val Grabber = Color(0xFFDDE5E2)
private val DoneFill = Color(0xFFE6EBE9)
private val DoneTimeFill = Color(0xFFDAE1DE)
private val DoneName = Color(0xFF8A939B)
private val DoneSub = Color(0xFFA3ABB2)
private val NowTag = Color(0xFF0B7A58)
private val NowTagFill = Color(0xFFE3F3EC)
private val RowHeight = 52.dp
private val RowGap = 4.dp

@Composable fun HomeScreen(dependencies: AppDependencies) {
    val vm = scheduleViewModel(dependencies)
    val requests = notificationsViewModel(dependencies)
    var day by rememberSaveable { mutableStateOf(today().toString()) }
    // Waiting requests come from their own request, not the full workspace snapshot.
    LaunchedEffect(Unit) { requests.loadPending() }
    LaunchedEffect(vm.timelineHighlight) {
        vm.timelineHighlight?.let { id -> vm.event(id) }?.let { day = dayOf(it.start).toString() }
    }
    val pending = requests.pending
    val marked = remember(vm.markedDays) { vm.markedDays.mapNotNull { runCatching { java.time.LocalDate.parse(it) }.getOrNull() }.toSet() }
    LaunchedEffect(day) { vm.selectHomeDay(day) }
    Column(Modifier.fillMaxSize().background(Soft).statusBarsPadding()) {
        if (dependencies.push.showsBanner()) PushDisabledBanner(dependencies.push, Modifier.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 6.dp))
        HomeCalendar(LocalDate.parse(day), marked) { day = it.toString() }
        if (pending.isNotEmpty()) Box(Modifier.padding(bottom = 6.dp)) { PendingRequestsSection(requests, dependencies.session, pending) }
        HomeDay(dependencies, vm, requests, day, Modifier.weight(1f))
        Box(Modifier.padding(horizontal = 20.dp, vertical = 8.dp)) {
            Button({ vm.startBooking(day); dependencies.router.openBooking() }, enabled = !vm.busy, modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).testTag("home-add"),
                colors = ButtonDefaults.buttonColors(containerColor = Ink, contentColor = Color.White)) {
                Text(s("home.addClient"), fontSize = 14.5.sp, fontWeight = FontWeight.Bold)
            }
        }
    }
}

// MARK: - Calendar

/** One week with ‹ › and swipe paging; the handle opens a scrolling month. Paging weeks selects the same weekday in the new week. */
@Composable private fun HomeCalendar(selected: LocalDate, marked: Set<LocalDate>, onSelect: (LocalDate) -> Unit) {
    val anchor = remember { weekStart(today()) }
    val center = 2600
    fun pageOf(date: LocalDate) = center + ChronoUnit.WEEKS.between(anchor, weekStart(date)).toInt()
    val pager = rememberPagerState(initialPage = pageOf(selected)) { 5201 }
    var expanded by rememberSaveable { mutableStateOf(false) }
    var visibleMonth by remember { mutableStateOf(YearMonth.from(selected)) }
    val scope = rememberCoroutineScope()
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    // Picked here or elsewhere: show that day's week.
    val current by rememberUpdatedState(selected)
    val select by rememberUpdatedState(onSelect)
    LaunchedEffect(selected) { if (!pager.isScrollInProgress && pager.settledPage != pageOf(selected)) pager.scrollToPage(pageOf(selected)) }
    // A week paged by swipe or arrow selects the same weekday in it.
    LaunchedEffect(pager) {
        snapshotFlow { pager.settledPage }.distinctUntilChanged().collect { page ->
            val shift = (page - pageOf(current)).toLong()
            if (shift != 0L) select(current.plusWeeks(shift))
        }
    }
    val monthHeight = RowHeight * 5 + RowGap * 4
    val height by animateDpAsState(if (expanded) monthHeight else RowHeight, spring(dampingRatio = .85f, stiffness = 380f), label = "calendar-height")
    val progress = ((height - RowHeight) / (monthHeight - RowHeight)).coerceIn(0f, 1f)
    val shownWeek = anchor.plusWeeks((pager.currentPage - center).toLong())
    val title = if (progress >= .5f) {
        val short = shortMonth(visibleMonth.atDay(1), locale)
        if (locale.language == "ru") "$short ${visibleMonth.year} г." else "$short ${visibleMonth.year}"
    } else {
        val end = shownWeek.plusDays(6)
        val endText = end.format(DateTimeFormatter.ofPattern("d MMMM", locale))
        if (shownWeek.month == end.month) "${shownWeek.dayOfMonth} — $endText" else shownWeek.format(DateTimeFormatter.ofPattern("d MMMM", locale)) + " — " + endText
    }
    Column(Modifier.padding(start = 16.dp, end = 16.dp, top = 4.dp, bottom = 14.dp).fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Color.White)
        .padding(start = 12.dp, end = 12.dp, top = 12.dp, bottom = 6.dp).testTag("home-calendar")) {
        Row(Modifier.fillMaxWidth().height(32.dp).padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(title, Modifier.weight(1f).testTag("home-calendar-title"), color = Ink,
                fontSize = if (progress >= .5f) 17.sp else 14.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            if (progress < .5f) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                CalendarArrow(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, s("home.previousWeek")) { scope.launch { pager.animateScrollToPage(pager.currentPage - 1) } }
                CalendarArrow(Icons.AutoMirrored.Rounded.KeyboardArrowRight, s("home.nextWeek")) { scope.launch { pager.animateScrollToPage(pager.currentPage + 1) } }
            }
        }
        Row(Modifier.fillMaxWidth().padding(top = 8.dp, bottom = 4.dp), horizontalArrangement = Arrangement.spacedBy(RowGap)) {
            listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun").forEach {
                Text(s("weekday.$it").uppercase(locale), Modifier.weight(1f), color = Faint, fontSize = 10.sp, fontWeight = FontWeight.SemiBold,
                    letterSpacing = .6.sp, textAlign = TextAlign.Center)
            }
        }
        Box(Modifier.fillMaxWidth().height(height)) {
            if (progress < 1f) HorizontalPager(pager, Modifier.fillMaxWidth().height(RowHeight).alpha(1f - progress).testTag("home-week")) { page ->
                WeekRow(anchor.plusWeeks((page - center).toLong()), selected, marked, null) { onSelect(it) }
            }
            // Built only while open or opening: the long week list is costly to lay out.
            if (progress > 0f) MonthWeeks(selected, marked, Modifier.alpha(progress), { visibleMonth = it }) { date ->
                onSelect(date); expanded = false
            }
        }
        // Tap, or drag down / up, to open or fold the month.
        Column(Modifier.fillMaxWidth().clickable { if (!expanded) visibleMonth = YearMonth.from(selected); expanded = !expanded }
            .pointerInput(Unit) {
                var total = 0f
                detectVerticalDragGestures(onDragStart = { total = 0f }, onDragEnd = {
                    if (total > 20f && !expanded) { visibleMonth = YearMonth.from(selected); expanded = true }
                    else if (total < -20f && expanded) expanded = false
                }) { _, amount -> total += amount }
            }
            .padding(top = 8.dp, bottom = 2.dp).testTag("home-calendar-handle"),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Box(Modifier.size(38.dp, 4.dp).clip(CircleShape).background(Grabber))
            Icon(Icons.Rounded.KeyboardArrowDown, s(if (expanded) "android.collapseCalendar" else "android.expandCalendar"),
                Modifier.size(16.dp).rotate(180f * progress), tint = Faint)
        }
    }
}

@Composable private fun CalendarArrow(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(28.dp).clip(CircleShape).background(ArrowFill).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, label, Modifier.size(18.dp), tint = Green)
    }
}

/** A week of day cells on the shared white surface. [month] only distinguishes the month list's test tags. */
@Composable private fun WeekRow(start: LocalDate, selected: LocalDate, marked: Set<LocalDate>, month: YearMonth?, onSelect: (LocalDate) -> Unit) {
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    Row(Modifier.fillMaxWidth().height(RowHeight), horizontalArrangement = Arrangement.spacedBy(RowGap)) {
        repeat(7) { index ->
            val date = start.plusDays(index.toLong())
            val chosen = date == selected
            val monthStart = date.dayOfMonth == 1
            Column(Modifier.weight(1f).fillMaxHeight()
                .clickable { onSelect(date) }.testTag((if (month != null) "home-month-" else "home-day-") + date),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                if (monthStart && !chosen) {
                    Text(shortMonth(date, locale), color = Ink, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                    Text(date.dayOfMonth.toString(), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                } else {
                    Box(Modifier.size(32.dp).background(if (chosen) Green else Color.Transparent, CircleShape)
                        .then(if (date == today() && !chosen) Modifier.border(1.5.dp, Green, CircleShape) else Modifier),
                        contentAlignment = Alignment.Center) {
                        Text(date.dayOfMonth.toString(), color = if (chosen) Color.White else Ink, fontSize = 15.sp,
                            fontWeight = if (chosen) FontWeight.Bold else FontWeight.SemiBold)
                    }
                    Box(Modifier.padding(top = 1.dp).size(4.dp).clip(CircleShape).background(if (date in marked) Green else Color.Transparent))
                }
            }
        }
    }
}

/** Standalone short month name: "ноябрь" → "Нояб.". */
private fun shortMonth(date: LocalDate, locale: Locale): String {
    val raw = date.format(DateTimeFormatter.ofPattern("LLL", locale)).trim()
    if (raw.isEmpty()) return ""
    return raw.replaceFirstChar { it.titlecase(locale) }
}

/** Weeks scrolling vertically from a year before the selected month; the month owning the top row sets the title. */
@Composable private fun MonthWeeks(selected: LocalDate, marked: Set<LocalDate>, modifier: Modifier, onMonth: (YearMonth) -> Unit, onSelect: (LocalDate) -> Unit) {
    val first = remember { weekStart(YearMonth.from(selected).atDay(1)).minusWeeks(52) }
    val list = rememberLazyListState(initialFirstVisibleItemIndex = 52)
    val month by remember { derivedStateOf { YearMonth.from(first.plusWeeks(list.firstVisibleItemIndex.toLong()).plusDays(6)) } }
    LaunchedEffect(Unit) { snapshotFlow { month }.distinctUntilChanged().collect { onMonth(it) } }
    LazyColumn(modifier.fillMaxWidth().height(RowHeight * 5 + RowGap * 4).testTag("home-month"), state = list, verticalArrangement = Arrangement.spacedBy(RowGap)) {
        items(52 + 104) { index -> WeekRow(first.plusWeeks(index.toLong()), selected, marked, month, onSelect) }
    }
}

// MARK: - Day list

private enum class Phase { DONE, NOW, NEXT }

@Composable private fun HomeDay(dependencies: AppDependencies, vm: ScheduleViewModel, requests: NotificationsViewModel, day: String, modifier: Modifier) {
    val date = LocalDate.parse(day)
    // Statuses follow the clock.
    var now by remember { mutableStateOf(Instant.now()) }
    LaunchedEffect(Unit) { while (true) { delay(30_000); now = Instant.now() } }
    val events = vm.homeEvents(day)
    val minute = ZonedDateTime.ofInstant(now, masterZone).let { it.hour * 60 + it.minute }
    val phases = events.map { event ->
        val start = minuteOf(event.start); val end = start + event.minutes.toInt()
        when {
            date < today() -> Phase.DONE
            date > today() -> Phase.NEXT
            end <= minute -> Phase.DONE
            start <= minute -> Phase.NOW
            else -> Phase.NEXT
        }
    }
    val paid = events.filter { it.kind == "booking" }
    val locale = Locale.forLanguageTag(LocalLanguage.current)
    Column(modifier) {
        Row(Modifier.fillMaxWidth().padding(start = 22.dp, end = 22.dp, top = 8.dp, bottom = 6.dp), verticalAlignment = Alignment.Bottom) {
            val dayText = date.format(DateTimeFormatter.ofPattern("d MMMM", locale))
            Text(if (date == today()) s("home.todayTitle", dayText) else date.format(DateTimeFormatter.ofPattern("EEEE", locale)).replaceFirstChar { it.titlecase(locale) } + ", " + dayText,
                Modifier.weight(1f).testTag("home-day-title"), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            if (paid.isNotEmpty()) Text(appointmentsCount(paid.size) + " · " + money(paid.sumOf { it.cost }), color = Muted, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
        }
        Box(Modifier.weight(1f)) {
            if (!vm.hasLoadedDay(day) && vm.dayLoadFailed != day) {
                Box(Modifier.fillMaxSize().testTag("home-day-loading"), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = Green)
                }
                return@Box
            }
            Refreshable(dependencies.session, onRefresh = { dependencies.session.refresh(day); requests.loadPending() }) {
                val list = rememberLazyListState()
                var selected by remember { mutableStateOf<String?>(null) }
                // Today: the visit in progress or the next one at the top (the last visit once all are
                // over), at once on opening, smoothly as visits finish. Other days open at the top.
                val focus = if (date != today()) 0 else phases.indexOfFirst { it != Phase.DONE }.takeIf { it >= 0 } ?: (events.size - 1)
                LaunchedEffect(day, vm.timelineHighlight) {
                    val highlighted = events.indexOfFirst { it.id == vm.timelineHighlight }
                    list.scrollToItem(if (highlighted >= 0) highlighted else maxOf(0, focus))
                }
                var writing by remember { mutableStateOf(false) }
                var shown by remember(day) { mutableIntStateOf(focus) }
                LaunchedEffect(focus) { if (focus != shown) { shown = focus; list.animateScrollToItem(maxOf(0, focus)) } }
                LazyColumn(Modifier.fillMaxSize().testTag("home-list"), state = list, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 12.dp),
                    verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    if (events.isEmpty()) item {
                        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 20.dp, vertical = 22.dp).testTag("home-empty"),
                            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            val closed = vm.isClosed(day)
                            val dayOff = !closed && vm.profile?.let { isDayOff(it, day) } == true
                            Text(s(if (closed) "schedule.dayClosedNotice" else if (dayOff) "schedule.dayOffNotice" else "home.dayEmptyTitle"), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
                            if (dayOff) Box(Modifier.padding(top = 6.dp)) { WorkScheduleButton(dependencies) }
                            else if (!closed) Text(s("home.dayEmptySubtitle"), color = Muted, fontSize = 12.5.sp, lineHeight = 18.sp, textAlign = TextAlign.Center)
                        }
                    }
                    itemsIndexed(events, key = { _, event -> event.id }) { index, event ->
                        val progress = if (phases[index] == Phase.NOW) {
                            val start = minuteOf(event.start); ((minute - start).toFloat() / event.minutes.coerceAtLeast(1)).coerceIn(0f, 1f)
                        } else 0f
                        Box(Modifier.border(2.dp, if (event.id == vm.timelineHighlight) Green else Color.Transparent, RoundedCornerShape(14.dp))) {
                            HomeRow(event, phases[index], progress, onNote = { writing = true; selected = event.id }) { if (event.kind == "booking") { writing = false; selected = event.id } }
                        }
                    }
                }
                Box(Modifier.fillMaxWidth().height(28.dp).background(Brush.verticalGradient(listOf(Soft, Soft.copy(alpha = 0f)))))
                events.firstOrNull { it.id == selected }?.let { event -> AppointmentSheet(dependencies, event, startEditing = writing) { selected = null; writing = false } }
            }
        }
    }
}

/** "1 запись", "3 записи", "5 записей". */
@Composable private fun appointmentsCount(value: Int): String {
    val form = if (LocalLanguage.current == "en") { if (value == 1) "One" else "Many" } else when {
        value % 100 in 11..14 -> "Many"
        value % 10 == 1 -> "One"
        value % 10 in 2..4 -> "Few"
        else -> "Many"
    }
    return s("home.appointments$form", value)
}

/** A visit of the day: grey once finished, outlined with a progress bar while it runs. Breaks have a dashed border and no price. */
@Composable private fun HomeRow(event: Event, phase: Phase, progress: Float, onNote: () -> Unit, onClick: () -> Unit) {
    val isBreak = event.kind == "break"
    val done = phase == Phase.DONE
    val current = phase == Phase.NOW
    val shape = RoundedCornerShape(18.dp)
    val slow = tween<Color>(600)
    val fill by animateColorAsState(if (done) DoneFill else if (isBreak) OffCard else Color.White, slow, label = "row-fill")
    val bar by animateColorAsState(if (done || isBreak) OffBar else serviceTint(event.services.firstOrNull()), slow, label = "row-bar")
    val timeFill by animateColorAsState(if (done) DoneTimeFill else if (current) Green else Soft, slow, label = "time-fill")
    val timeText by animateColorAsState(if (done) Faint else if (current) Color.White else Ink, slow, label = "time-text")
    val name by animateColorAsState(if (done) DoneName else Ink, slow, label = "name")
    val sub by animateColorAsState(if (done) DoneSub else Muted, slow, label = "sub")
    val width by animateFloatAsState(progress, tween(1000), label = "progress")
    Box(Modifier.fillMaxWidth().height(IntrinsicSize.Min).clip(shape).background(fill)
        .then(if (isBreak && !done) Modifier.dashedBorder(OffBorder, 18.dp) else if (current) Modifier.border(1.5.dp, Green, shape) else Modifier)
        .clickable(enabled = !isBreak, onClick = onClick).testTag("home-row-${event.id}")) {
        Row(Modifier.fillMaxWidth().padding(start = 10.dp, end = 14.dp, top = 7.dp, bottom = 7.dp),
            horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.padding(vertical = 2.dp).width(4.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp)).background(bar))
            Box(Modifier.size(50.dp, 42.dp).clip(RoundedCornerShape(14.dp)).background(timeFill), contentAlignment = Alignment.Center) {
                Text(timeOf(event.start), color = timeText, fontSize = 12.sp, fontWeight = FontWeight.Bold)
            }
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(if (isBreak) s("schedule.breakLabel") else event.clientName, color = name, fontSize = 14.sp, fontWeight = FontWeight.SemiBold,
                    maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text((if (isBreak) "" else event.services.joinToString(", ") { it.name } + " · ") + durationLabel(event.minutes),
                    color = sub, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(3.dp)) {
                if (!isBreak && event.discount != null) {
                    // Discounted: the full price struck through, then what the client pays.
                    Text(money(event.fullCost), color = DoneSub, fontSize = 11.sp, textDecoration = androidx.compose.ui.text.style.TextDecoration.LineThrough)
                    Row(horizontalArrangement = Arrangement.spacedBy(3.dp), verticalAlignment = Alignment.CenterVertically, modifier = Modifier.testTag("home-discount-${event.id}")) {
                        PriceTagIcon(size = 10.dp)
                        Text(money(event.cost), color = DiscountText, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                    }
                } else if (!isBreak) Text(money(event.cost), color = sub, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                val hasNote = !isBreak && event.note.isNotBlank()
                Row(horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (hasNote) Icon(Icons.AutoMirrored.Rounded.Notes, s("clientCard.note"), Modifier.size(13.dp).testTag("note-icon-${event.id}"), tint = Faint)
                    if ((done && !isBreak) || current) Text(s(if (done) "appointment.statusDone" else "home.inProgress"),
                        Modifier.clip(CircleShape).background(if (done) DoneTimeFill else NowTagFill).padding(horizontal = 8.dp, vertical = 2.dp).testTag(if (done) "tag-done" else "tag-now"),
                        color = if (done) Muted else NowTag, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                }
                // A finished visit without a note: one tap opens the sheet ready to write.
                if (done && !isBreak && !hasNote) Text(s("visitNote.homeChip"), Modifier.clip(CircleShape).border(1.dp, Color(0xFFCFE5DA), CircleShape)
                    .clickable(onClick = onNote).padding(horizontal = 8.dp, vertical = 2.dp).testTag("note-chip-${event.id}"), color = NowTag, fontSize = 11.sp, fontWeight = FontWeight.SemiBold)
            }
        }
        if (current && !isBreak) Box(Modifier.align(Alignment.BottomStart).fillMaxWidth(width).height(3.dp).background(Green))
    }
}
