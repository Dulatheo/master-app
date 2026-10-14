package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.*
import java.time.format.DateTimeFormatter
import java.util.Locale

private val Faint = Color(0xFF9AA2AA)
private val Secondary = Color(0xFF5B646D)
private fun grouped(minor: Long): String = PriceGroupingTransformation().filter(AnnotatedString(priceInput(minor))).text.text

@OptIn(ExperimentalMaterial3Api::class)
@Composable fun HistoryScreen(state: AppState) {
    var period by rememberSaveable { mutableStateOf(HistoryPeriod.MONTH) }
    var filter by rememberSaveable { mutableStateOf(HistoryFilter.ALL) }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    val all = appointmentHistory(state.workspace!!.events, period)
    val shown = all.filter { it.matches(filter) }
    val days = shown.groupBy { dayOf(it.start) }
    val lang = LocalLanguage.current
    BackHandler { state.history = false }
    Column(Modifier.fillMaxSize()) {
        PageTop(s("history.title"), onBack = { state.history = false })
        Refreshable(state, Modifier.weight(1f)) {
            LazyColumn(Modifier.fillMaxSize().testTag("history-list"), contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                item {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(999.dp)).background(Color.White).padding(4.dp), horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                        HistoryPeriod.entries.forEach { item ->
                            Text(s(item.key), Modifier.weight(1f).clip(RoundedCornerShape(999.dp)).background(if (period == item) Green else Color.Transparent)
                                .clickable { period = item }.padding(vertical = 9.dp), color = if (period == item) Color.White else Secondary,
                                fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                        }
                    }
                }
                item {
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(vertical = 16.dp, horizontal = 8.dp).height(IntrinsicSize.Min)) {
                        HistoryStat(all.count { it.matches(HistoryFilter.DONE) }.toString(), s("history.statDone"))
                        VerticalDivider(color = Color(0xFFEEF2F0))
                        HistoryStat(grouped(historyRevenue(all)), s("history.statRevenue"))
                        VerticalDivider(color = Color(0xFFEEF2F0))
                        HistoryStat(all.count { !it.matches(HistoryFilter.DONE) }.toString(), s("history.statCancelled"))
                    }
                }
                item {
                    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        HistoryFilter.entries.forEach { item ->
                            Text(s(item.key), Modifier.clip(RoundedCornerShape(999.dp)).background(if (filter == item) Ink else Color.White)
                                .clickable { filter = item }.padding(horizontal = 12.dp, vertical = 7.dp),
                                color = if (filter == item) Color.White else Secondary, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
                if (shown.isEmpty()) item {
                    Text(s("history.empty"), Modifier.fillMaxWidth().padding(vertical = 40.dp).testTag("history-empty"), color = Faint, fontSize = 13.5.sp, textAlign = TextAlign.Center)
                }
                items(days.entries.toList(), key = { it.key.toString() }) { (day, events) ->
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp).padding(top = 6.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(day.format(DateTimeFormatter.ofPattern("d MMM, EEEE", Locale.forLanguageTag(lang))).uppercase(Locale.forLanguageTag(lang)),
                                color = Faint, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
                            val total = historyRevenue(events)
                            if (total > 0) Text(grouped(total) + " ₸", color = Faint, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
                        }
                        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 16.dp, vertical = 2.dp)) {
                            events.forEachIndexed { index, event ->
                                HistoryRow(event) { selectedId = event.id }
                                if (index < events.lastIndex) HorizontalDivider(color = Color(0xFFF1F5F3))
                            }
                        }
                    }
                }
                item {
                    Text(s("history.pendingHint"), Modifier.fillMaxWidth().padding(horizontal = 12.dp).testTag("history-pending-hint"),
                        color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
                }
            }
        }
    }
    all.firstOrNull { it.id == selectedId }?.let { event ->
        ModalBottomSheet(onDismissRequest = { selectedId = null }, containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)) {
            HistoryDetail(state, event)
        }
    }
}

/** Visuals of a history status: label key, text color, pill background. */
private data class StatusStyle(val key: String, val foreground: Color, val background: Color)
private val NoShowText = Color(0xFFB0532F)
private val NoShowTint = Color(0xFFFBEAE3)
private val NoShowFill = Color(0xFFD9653B)
private fun statusStyle(event: Event) = when (event.status) {
    "cancelled" -> StatusStyle("history.statusCancelled", Muted, Color(0xFFF1F3F5))
    "no_show" -> StatusStyle("history.statusNoShow", NoShowText, NoShowTint)
    else -> StatusStyle("history.statusDone", Color(0xFF0B7A58), Mint)
}

@Composable private fun StatusPill(event: Event, large: Boolean = false) {
    val style = statusStyle(event)
    Text(s(style.key), Modifier.clip(RoundedCornerShape(999.dp)).background(style.background)
        .padding(horizontal = if (large) 10.dp else 8.dp, vertical = if (large) 4.dp else 2.dp),
        color = style.foreground, fontSize = if (large) 12.sp else 10.5.sp, fontWeight = FontWeight.SemiBold)
}

/** Details of one past appointment; a finished visit can be marked as a no-show and restored. */
@Composable private fun HistoryDetail(state: AppState, event: Event) {
    var confirming by remember(event.id) { mutableStateOf(false) }
    val lang = LocalLanguage.current
    val locale = Locale.forLanguageTag(lang)
    val done = event.matches(HistoryFilter.DONE)
    val price = grouped(event.cost) + " ₸"
    Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(start = 20.dp, end = 20.dp, bottom = 34.dp).testTag("history-detail")) {
        Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Top) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                Text(event.clientName, color = Ink, fontSize = 21.sp, fontWeight = FontWeight.Bold, letterSpacing = (-0.2).sp)
                if (event.clientPhone.isNotBlank()) Text("+7 " + KazakhstanPhoneMask().filter(AnnotatedString(nationalPhone(event.clientPhone))).text.text, color = Faint, fontSize = 13.sp)
            }
            StatusPill(event, large = true)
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
            DetailRow(s("history.detailTime")) { Text("${timeOf(event.start)} – ${timeOf(event.end)} · ${event.minutes} ${s("home.minutes")}", fontWeight = FontWeight.SemiBold) }
            HorizontalDivider(color = Color(0xFFE6ECE9))
            DetailRow(s("history.detailPrice")) {
                Text(price, fontWeight = FontWeight.Bold, textDecoration = if (done) TextDecoration.None else TextDecoration.LineThrough)
            }
        }
        if (event.note.isNotBlank()) Text(androidx.compose.ui.text.buildAnnotatedString {
            pushStyle(androidx.compose.ui.text.SpanStyle(color = Ink, fontWeight = FontWeight.SemiBold)); append(s("history.detailNote") + " "); pop()
            append(event.note)
        }, Modifier.padding(top = 12.dp), color = Secondary, fontSize = 13.sp, lineHeight = 19.sp)
        Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            when {
                done && confirming -> {
                    Text(s("history.noShowConfirm", price), Modifier.fillMaxWidth(), color = Secondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                        DetailAction(s("history.noShowCancel"), Secondary, Soft, !state.busy, Modifier.weight(1f)) { confirming = false }
                        DetailAction(s("history.noShowYes"), Color.White, NoShowFill, !state.busy, Modifier.weight(1f).testTag("history-no-show-confirm")) {
                            state.setNoShow(event.id, true) { confirming = false }
                        }
                    }
                }
                done -> {
                    Text(s("history.noShowHint"), Modifier.fillMaxWidth(), color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
                    DetailAction(s("history.markNoShow"), NoShowText, NoShowTint, !state.busy, Modifier.testTag("history-mark-no-show")) { confirming = true }
                }
                event.status == "no_show" -> DetailAction(s("history.restoreDone"), Color(0xFF0B7A58), Mint, !state.busy, Modifier.testTag("history-restore")) {
                    state.setNoShow(event.id, false)
                }
            }
        }
    }
}

@Composable private fun DetailRow(title: String, value: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 11.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(title, color = Secondary, fontSize = 13.5.sp)
        Spacer(Modifier.weight(1f))
        CompositionLocalProvider(LocalTextStyle provides LocalTextStyle.current.copy(fontSize = 13.5.sp, color = Ink)) { value() }
    }
}

@Composable private fun DetailAction(label: String, foreground: Color, background: Color, enabled: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    Text(label, modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = 15.dp),
        color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}

@Composable private fun RowScope.HistoryStat(value: String, label: String) {
    Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Text(value, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
        Text(label, color = Faint, fontSize = 11.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable private fun HistoryRow(event: Event, onClick: () -> Unit) {
    val missed = !event.matches(HistoryFilter.DONE)
    Row(Modifier.fillMaxWidth().clickable(onClick = onClick).testTag("history-row-${event.id}").padding(vertical = 12.dp).height(IntrinsicSize.Min).alpha(if (missed) 0.75f else 1f),
        horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(timeOf(event.start), Modifier.width(46.dp), fontSize = 13.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Box(Modifier.width(4.dp).fillMaxHeight().clip(RoundedCornerShape(2.dp)).background(serviceTint(event.services.firstOrNull())))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(event.clientName, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(event.services.joinToString(", ") { it.name }, color = Faint, fontSize = 12.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(grouped(event.cost) + " ₸", fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold,
                textDecoration = if (missed) TextDecoration.LineThrough else TextDecoration.None)
            StatusPill(event)
        }
    }
}
