package kz.masterapp.android.features.history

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
import kz.masterapp.android.AppState
import kz.masterapp.android.AppointmentSheet
import kz.masterapp.android.Green
import kz.masterapp.android.Ink
import kz.masterapp.android.LocalLanguage
import kz.masterapp.android.Mint
import kz.masterapp.android.Muted
import kz.masterapp.android.PageTop
import kz.masterapp.android.PriceGroupingTransformation
import kz.masterapp.android.Refreshable
import kz.masterapp.android.s
import kz.masterapp.android.serviceTint
import kz.masterapp.core.*
import java.time.format.DateTimeFormatter
import java.util.Locale

private val Faint = Color(0xFF9AA2AA)
private val Secondary = Color(0xFF5B646D)
private fun grouped(minor: Long): String = PriceGroupingTransformation().filter(AnnotatedString(priceInput(minor))).text.text

@Composable fun HistoryScreen(state: AppState) {
    var period by rememberSaveable { mutableStateOf(HistoryPeriod.MONTH) }
    var filter by rememberSaveable { mutableStateOf(HistoryFilter.ALL) }
    var selectedId by rememberSaveable { mutableStateOf<String?>(null) }
    val vm = historyViewModel(state)
    LaunchedEffect(period, filter) { vm.load(period, filter) }
    val listState = androidx.compose.foundation.lazy.rememberLazyListState()
    val lastVisible by remember { derivedStateOf { listState.layoutInfo.visibleItemsInfo.lastOrNull()?.key as? String } }
    LaunchedEffect(lastVisible, vm.items.size, vm.cursor) { vm.loadMoreIfNeeded(lastVisible) }
    val lang = LocalLanguage.current
    // TODO(arch): module 8b - the screen flag moves to the router.
    BackHandler { state.historyScreen = false }
    Column(Modifier.fillMaxSize()) {
        PageTop(s("history.title"), onBack = { state.historyScreen = false })
        // TODO(arch): module 8a - Refreshable still takes AppState for the global refresh.
        Refreshable(state, Modifier.weight(1f), refreshing = vm.refreshing, onRefresh = { vm.refresh() }) {
            LazyColumn(Modifier.fillMaxSize().testTag("history-list"), state = listState, contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 16.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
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
                        HistoryStat(vm.stats.done.toString(), s("history.statDone"))
                        VerticalDivider(color = Color(0xFFEEF2F0))
                        HistoryStat(grouped(vm.stats.revenue), s("history.statRevenue"))
                        VerticalDivider(color = Color(0xFFEEF2F0))
                        HistoryStat(vm.stats.cancelled.toString(), s("history.statCancelled"))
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
                if (vm.showsEmpty) item {
                    Text(s("history.empty"), Modifier.fillMaxWidth().padding(vertical = 40.dp).testTag("history-empty"), color = Faint, fontSize = 13.5.sp, textAlign = TextAlign.Center)
                }
                vm.days.forEach { (day, events) ->
                    item(key = "day-$day") {
                        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp).padding(top = 6.dp), horizontalArrangement = Arrangement.SpaceBetween) {
                            Text(day.format(DateTimeFormatter.ofPattern("d MMM, EEEE", Locale.forLanguageTag(lang))).uppercase(Locale.forLanguageTag(lang)), color = Faint, fontSize = 10.5.sp)
                        }
                    }
                    items(events, key = { it.id }) { event ->
                        Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 16.dp)) {
                            HistoryRow(event) { selectedId = event.id }
                        }
                    }
                }
                if (vm.loading) item {
                    Box(Modifier.fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) { CircularProgressIndicator(color = Green) }
                }
                item {
                    Text(s("history.pendingHint"), Modifier.fillMaxWidth().padding(horizontal = 12.dp).testTag("history-pending-hint"),
                        color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
                }
            }
        }
    }
    vm.event(selectedId)?.let { event ->
        // TODO(arch): module 6 - the appointment sheet moves to the bookings module.
        AppointmentSheet(state, event) { selectedId = null }
    }
}

/** Visuals of a history status: label key, text color, pill background. */
private data class StatusStyle(val key: String, val foreground: Color, val background: Color)
private val NoShowText = Color(0xFFB0532F)
private val NoShowTint = Color(0xFFFBEAE3)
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
