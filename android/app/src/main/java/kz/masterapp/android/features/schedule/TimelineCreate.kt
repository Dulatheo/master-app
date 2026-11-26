@file:OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class, androidx.compose.material3.ExperimentalMaterial3Api::class)
package kz.masterapp.android.features.schedule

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
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.Check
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
import kz.masterapp.android.*
import kz.masterapp.android.shared.TimelineDraft
import kz.masterapp.android.shared.timelineIsPast
import kz.masterapp.android.shared.workRange
import kz.masterapp.core.*
import java.time.LocalDate
import java.time.format.DateTimeFormatter
import java.util.Locale

// Quick create on the calendar timeline (design "Schedule Calendar"): a bottom sheet
// over a dimmed screen with a dashed "ghost" of the future block on the timeline.
// Creates a break or a booking for a client with one or more services.

private val Field = Color(0xFFF2F6F4)
private val Label = Color(0xFF5B646D)
private val Faint = Color(0xFF9AA2AA)
private val Dashed = Color(0xFFC9D3CE)
private val MintSoft = Color(0xFFEEF6F3)
private val ConflictText = Color(0xFFB0532F)
private val ConflictTint = Color(0xFFFBEAE3)
private val Durations = listOf(15, 30, 45, 60, 90, 120, 180)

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
@Composable fun TimelineCreateOverlay(dependencies: AppDependencies) {
    val vm = scheduleViewModel(dependencies)
    val draft = vm.draft
    val dim by animateFloatAsState(if (draft != null) 1f else 0f, tween(250), label = "dim")
    if (dim > 0f) Box(Modifier.fillMaxSize().background(Ink.copy(alpha = .38f * dim))
        .clickable(remember { MutableInteractionSource() }, null, enabled = draft != null && !vm.busy) { vm.closeDraft() })
    BackHandler(draft != null) { if (!vm.busy) vm.closeDraft() }
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.BottomCenter) {
        AnimatedVisibility(draft != null, enter = slideInVertically(spring(dampingRatio = .86f, stiffness = 380f)) { it },
            exit = slideOutVertically(tween(250)) { it } + fadeOut(tween(200))) {
            // Keep the last draft while the sheet slides away.
            var shown by remember { mutableStateOf(draft) }
            if (draft != null) shown = draft
            shown?.let { TimelineCreateSheet(vm, it) }
        }
    }
}

@Composable private fun TimelineCreateSheet(vm: ScheduleViewModel, draft: TimelineDraft) {
    var pickingClient by remember { mutableStateOf(false) }
    val profile = vm.profile!!
    val date = LocalDate.parse(draft.day)
    val range = profile.workRange(date) ?: (540 until 1260)
    val close = range.last + 1
    // The picked services, in the order they were picked.
    val services = draft.serviceIds.mapNotNull { id -> profile.services.find { it.id == id } }
    val breakWord = s("timeline.conflictBreak")
    val conflicts = vm.conflicts(draft.day, draft.start, draft.end, breakWord)
    val canSave = conflicts.isEmpty() && draft.isLongEnough && !vm.busy && !timelineIsPast(draft.day, draft.start)
    fun update(change: (TimelineDraft) -> TimelineDraft) = vm.updateDraft(change)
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
            Box(Modifier.size(30.dp).clip(CircleShape).background(Field).clickable(enabled = !vm.busy) { vm.closeDraft() }.testTag("timeline-close"), contentAlignment = Alignment.Center) {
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
                        val busy = minute != draft.start && (timelineIsPast(draft.day, minute) || vm.conflicts(draft.day, minute, minute + 15, breakWord).isNotEmpty())
                        Chip(minuteLabel(minute), minute == draft.start, busy) { update { it.copy(start = minute, minutes = minOf(it.minutes, maxOf(15, close - minute))) } }
                    }
                }
                Text(s("timeline.duration"), Modifier.padding(top = 2.dp), color = Faint, fontSize = 11.5.sp)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Durations.forEach { minutes ->
                        val tooShort = minutes < draft.minimumMinutes
                        Chip(longDuration(minutes), minutes == draft.minutes, tooShort) { if (!tooShort) update { it.copy(minutes = minutes) } }
                    }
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
            ClearButton { update { it.copy(client = null, clientIsNew = false, serviceIds = emptyList(), open = null) } }
        }
        // Services (only after a client)
        if (client != null) {
            val listOpen = draft.open == "services"
            val toggleList = { update { it.copy(open = if (listOpen) null else "services") } }
            // Adds or removes a service; the visit then lasts as long as its services (within the working day).
            fun toggle(item: Service) = update { current ->
                val ids = if (item.id in current.serviceIds) current.serviceIds - item.id else current.serviceIds + item.id
                val picked = ids.mapNotNull { id -> profile.services.find { it.id == id } }
                val minutes = if (picked.isEmpty()) current.minutes else minOf(picked.sumOf { maxOf(5, it.minutes) }, close - current.start).coerceAtLeast(15)
                current.copy(serviceIds = ids, minutes = minutes, open = if (picked.isEmpty()) "services" else null)
            }
            if (services.isEmpty()) Row(Modifier.fillMaxWidth().heightIn(min = 46.dp).clip(RoundedCornerShape(18.dp)).dashedBorder(if (listOpen) Green else Dashed, 18.dp)
                .clickable { toggleList() }.padding(horizontal = 14.dp, vertical = 12.dp).testTag("timeline-service"),
                verticalAlignment = Alignment.CenterVertically) {
                Text(s("timeline.chooseService"), Modifier.weight(1f), color = Faint, fontSize = 14.sp)
                Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(18.dp).rotate(if (listOpen) 180f else 0f), tint = Faint)
            } else {
                services.forEach { service ->
                    val tint = serviceTint(service)
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).background(tint.copy(alpha = .14f)).padding(horizontal = 14.dp, vertical = 12.dp)
                        .testTag("timeline-chosen-${service.id}"),
                        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(40.dp).clip(CircleShape).background(Color.White), contentAlignment = Alignment.Center) { Box(Modifier.size(12.dp).clip(CircleShape).background(tint)) }
                        Column(Modifier.weight(1f).clickable { toggleList() }) {
                            Text(service.name, color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                            Text("${longDuration(service.minutes)} · ${money(service.priceMinor)}", color = Label, fontSize = 12.5.sp, maxLines = 1)
                        }
                        ClearButton { toggle(service) }
                    }
                }
                if (services.size < profile.services.size) {
                    val tint = if (listOpen) Green else Label
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp)).dashedBorder(if (listOpen) Green else Dashed, 18.dp)
                        .clickable { toggleList() }.padding(horizontal = 14.dp, vertical = 11.dp).testTag("timeline-add-service"),
                        horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.Add, null, Modifier.size(16.dp), tint = tint)
                        Text(s("timeline.addService"), Modifier.weight(1f), color = tint, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                        Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(18.dp).rotate(if (listOpen) 180f else 0f), tint = tint)
                    }
                }
            }
            if (listOpen) Column(Modifier.fillMaxWidth().offset(y = (-6).dp).heightIn(max = 196.dp).clip(RoundedCornerShape(18.dp)).background(Field)
                .verticalScroll(rememberScrollState()).padding(horizontal = 6.dp, vertical = 4.dp)) {
                profile.services.forEach { item ->
                    val picked = item.id in draft.serviceIds
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(if (picked) Color.White else Color.Transparent)
                        .clickable { toggle(item) }
                        .padding(horizontal = 8.dp, vertical = 10.dp).testTag("timeline-service-${item.id}"),
                        horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(9.dp).clip(CircleShape).background(serviceTint(item)))
                        Text(item.name, Modifier.weight(1f), color = Ink, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("${longDuration(item.minutes)} · ${money(item.priceMinor)}", color = Muted, fontSize = 12.5.sp, maxLines = 1)
                        if (picked) Icon(Icons.Rounded.Check, null, Modifier.size(16.dp), tint = Green)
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
                vm.createFromTimeline(true, breakTitle, whenText)
            }
            val ready = client != null && services.isNotEmpty() && canSave
            val label = s(when { client == null -> "timeline.bookClient"; services.isEmpty() -> "timeline.chooseService"; else -> "timeline.create" })
            val subtitle = if (client != null && services.isNotEmpty()) "${client.name} · ${services.joinToString(", ") { it.name }} · $whenText" else ""
            SheetButton(label, if (ready) Color.White else Color(0xFF5F9A85), if (ready) Green else Color(0xFFCFE9DE), ready, Modifier.weight(1f).testTag("timeline-create")) {
                vm.createFromTimeline(false, apptTitle, subtitle)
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
                ClientPickerContent(vm.clients, { vm.loadClients() }) { picked, isNew ->
                    update { it.copy(client = picked, clientIsNew = isNew, serviceIds = if (it.client?.id == picked.id) it.serviceIds else emptyList(),
                        open = if (it.client?.id == picked.id && it.serviceIds.isNotEmpty()) it.open else "services") }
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
