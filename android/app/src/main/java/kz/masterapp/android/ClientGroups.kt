@file:OptIn(androidx.compose.material3.ExperimentalMaterial3Api::class, androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
package kz.masterapp.android

import androidx.activity.compose.BackHandler
import androidx.compose.animation.animateColorAsState
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.snapping.rememberSnapFlingBehavior
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.rounded.KeyboardArrowDown
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawWithContent
import androidx.compose.ui.graphics.BlendMode
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.CompositingStrategy
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import kz.masterapp.core.*

// "Группы клиентов": the master's thresholds for New / Regular / Lapsed clients.
// The server decides each client's group from completed visits, so iOS and
// Android always agree; this screen edits the thresholds and previews counts.

/** Colours per group, from the "Клиенты" and "Группы клиентов" designs. */
data class GroupStyle(val dot: Color, val fill: Color, val text: Color)
fun groupStyle(group: String): GroupStyle = when (group) {
    "new" -> GroupStyle(Color(0xFF0F9E72), Color(0xFFE3F3EC), Color(0xFF0B7A58))
    "regular" -> GroupStyle(Color(0xFF3A7BD5), Color(0xFFE6EEFA), Color(0xFF2F66B3))
    "lapsed" -> GroupStyle(Color(0xFFE08A2E), Color(0xFFFCEFE0), Color(0xFFB86A1C))
    else -> GroupStyle(Color(0xFFB0532F), Color(0xFFFBEAE3), Color(0xFFB0532F))
}

/** Russian-style plural forms shared by Kazakh; English uses one / many. */
@Composable fun plural(prefix: String, value: Int): String {
    val form = if (LocalLanguage.current == "en") { if (value == 1) "One" else "Many" } else when {
        value % 100 in 11..14 -> "Many"
        value % 10 == 1 -> "One"
        value % 10 in 2..4 -> "Few"
        else -> "Many"
    }
    return s("plural.$prefix$form", value)
}

private enum class GroupField(val group: String, val hint: String, val options: List<Int>, val visits: Boolean = false) {
    NewDays("new", "clientGroups.pickNew", ClientGroupSettings.NewOptions),
    RegularVisits("regular", "clientGroups.pickRegularVisits", ClientGroupSettings.RegularVisitOptions, visits = true),
    RegularDays("regular", "clientGroups.pickRegularDays", ClientGroupSettings.RegularDayOptions),
    LapsedDays("lapsed", "clientGroups.pickLapsed", ClientGroupSettings.LapsedOptions);

    fun get(v: ClientGroupSettings) = when (this) { NewDays -> v.newDays; RegularVisits -> v.regularVisits; RegularDays -> v.regularDays; LapsedDays -> v.lapsedDays }
    fun set(v: ClientGroupSettings, x: Int) = when (this) {
        NewDays -> v.copy(newDays = x); RegularVisits -> v.copy(regularVisits = x); RegularDays -> v.copy(regularDays = x); LapsedDays -> v.copy(lapsedDays = x)
    }
}

private val Label = Color(0xFF3D454D)
private val Divider = Color(0xFFF1F5F3)
private val PillOpen = Color(0xFFD4EFE2)
private val ErrorFill = Color(0xFFFBEAE3)
private val ErrorText = Color(0xFFB0532F)
private val ResetOff = Color(0xFFB8C0C6)
private val SaveOff = Color(0xFFC9D6D0)

@Composable fun ClientGroupsScreen(state: AppState) {
    BackHandler { state.groupsScreen = false }
    var draft by remember { mutableStateOf<ClientGroupSettings?>(null) }
    var counts by remember { mutableStateOf<ClientGroupCounts?>(null) }
    var failed by remember { mutableStateOf(false) }
    var editing by remember { mutableStateOf<GroupField?>(null) }
    // New and long-ago limit each other; the hint goes to the one changed last.
    var conflict by remember { mutableStateOf(GroupField.LapsedDays) }
    val value = draft ?: state.clientGroups
    val scope = rememberCoroutineScope()
    val error = when {
        value.valid -> null
        conflict == GroupField.NewDays -> s("clientGroups.mustBeShorter", plural("day", value.lapsedDays))
        else -> s("clientGroups.mustExceed", plural("day", value.newDays))
    }
    suspend fun reload() {
        try {
            val page = state.clientGroupsPage(draft?.takeIf { it.valid })
            if (draft == null || draft!!.valid) counts = page.counts
            failed = false
        } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { failed = true }
    }
    LaunchedEffect(Unit) { reload() }
    // Live counts: each change previews with the unsaved values.
    LaunchedEffect(draft) { if (draft?.valid == true) { delay(250); reload() } }
    Column(Modifier.fillMaxSize().background(Soft).testTag("client-groups")) {
        PageTop(s("more.clientGroups"), { state.groupsScreen = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(s("clientGroups.intro"), Modifier.padding(horizontal = 4.dp).padding(bottom = 4.dp), color = Muted, fontSize = 13.sp, lineHeight = 19.sp)
            if (failed) Text(s("clientGroups.loadFailed"), Modifier.padding(horizontal = 4.dp), color = ErrorText, fontSize = 13.sp)
            GroupCard("new", s("clientGroups.newSentence"), mapOf("days" to GroupField.NewDays), value, counts, editing,
                error.takeIf { conflict == GroupField.NewDays }) { editing = it }
            GroupCard("regular", s("clientGroups.regularSentence"), mapOf("visits" to GroupField.RegularVisits, "days" to GroupField.RegularDays), value, counts, editing) { editing = it }
            GroupCard("lapsed", s("clientGroups.lapsedSentence"), mapOf("days" to GroupField.LapsedDays), value, counts, editing,
                error.takeIf { conflict == GroupField.LapsedDays }) { editing = it }
            Text(s("clientGroups.reset"), Modifier.align(Alignment.CenterHorizontally).padding(top = 6.dp).clip(CircleShape)
                .clickable(enabled = value != ClientGroupSettings.Defaults) { draft = ClientGroupSettings.Defaults }
                .padding(horizontal = 18.dp, vertical = 10.dp).testTag("groups-reset"),
                color = if (value == ClientGroupSettings.Defaults) ResetOff else Green, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold)
            Text(s("clientGroups.blockedNote"), Modifier.fillMaxWidth().padding(horizontal = 12.dp), color = Faint, fontSize = 12.sp, textAlign = TextAlign.Center)
        }
        HorizontalDivider(color = Color(0xFFE3E9E6))
        val enabled = value.valid && !state.busy
        Text(s("clientGroups.save"), Modifier.padding(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 12.dp).fillMaxWidth().clip(CircleShape)
            .background(if (enabled) Green else SaveOff).clickable(enabled = enabled) {
                state.saveClientGroups(value) { draft = null; scope.launch { reload() } }
            }.padding(vertical = 15.dp).testTag("groups-save"), color = Color.White, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
    editing?.let { field ->
        GroupWheelSheet(field, field.get(value), counts?.of(field.group), if (field == conflict) error else null,
            { if (field == GroupField.NewDays || field == GroupField.LapsedDays) conflict = field; draft = field.set(value, it) }) { editing = null }
    }
}

private val Faint = Color(0xFF9AA2AA)

@Composable private fun GroupCard(group: String, sentence: String, fields: Map<String, GroupField>, value: ClientGroupSettings, counts: ClientGroupCounts?,
                                  editing: GroupField?, error: String? = null, open: (GroupField) -> Unit) {
    val style = groupStyle(group)
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(horizontal = 17.dp, vertical = 16.dp).testTag("group-$group"),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(horizontalArrangement = Arrangement.spacedBy(9.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(10.dp).clip(CircleShape).background(style.dot))
            Text(s("clientGroups.$group"), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        }
        // "Не меньше {visits} за последние {days}": words and tappable values wrap like text.
        FlowRow(horizontalArrangement = Arrangement.spacedBy(4.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Regex("\\{(\\w+)\\}|[^\\s{]+").findAll(sentence).forEach { match ->
                val field = match.groupValues[1].takeIf { it.isNotEmpty() }?.let { fields[it] }
                if (field == null) Text(match.value, Modifier.height(34.dp).wrapContentHeight(Alignment.CenterVertically), color = Label, fontSize = 15.sp)
                else ValuePill(field, value, (field == GroupField.NewDays || field == GroupField.LapsedDays) && error != null, editing == field) { open(field) }
            }
        }
        error?.let { Text(it, Modifier.offset(y = (-4).dp), color = ErrorText, fontSize = 12.5.sp) }
        HorizontalDivider(color = Divider)
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(s("clientGroups.inGroup"), Modifier.weight(1f), color = Muted, fontSize = 13.sp)
            Text(counts?.let { plural("client", it.of(group)) } ?: "—", Modifier.testTag("count-$group"), color = style.text, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable private fun ValuePill(field: GroupField, value: ClientGroupSettings, bad: Boolean, open: Boolean, onClick: () -> Unit) {
    val fill by animateColorAsState(if (bad) ErrorFill else if (open) PillOpen else Mint, label = "pill")
    val label = plural(if (field.visits) "visit" else "day", field.get(value))
    Row(Modifier.height(34.dp).clip(RoundedCornerShape(12.dp)).background(fill).clickable(onClick = onClick).padding(horizontal = 12.dp).testTag("pill-${field.name}"),
        horizontalArrangement = Arrangement.spacedBy(5.dp), verticalAlignment = Alignment.CenterVertically) {
        Text(label, color = if (bad) ErrorText else Color(0xFF0B7A58), fontSize = 15.sp, fontWeight = FontWeight.Bold)
        Icon(Icons.Rounded.KeyboardArrowDown, null, Modifier.size(14.dp), tint = if (bad) ErrorText else Color(0xFF0B7A58))
    }
}

/** Bottom sheet with a snapping wheel, as in the design: rows of 44 dp, the chosen one on a soft band, fading edges. */
@Composable private fun GroupWheelSheet(field: GroupField, current: Int, count: Int?, error: String?, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    val style = groupStyle(field.group)
    val options = field.options
    val row = 44.dp
    val list = rememberLazyListState(initialFirstVisibleItemIndex = options.indexOf(current).coerceAtLeast(0))
    val scope = rememberCoroutineScope()
    val selected by remember { derivedStateOf { list.firstVisibleItemIndex + if (list.firstVisibleItemScrollOffset > 0 && list.layoutInfo.visibleItemsInfo.firstOrNull()?.let { list.firstVisibleItemScrollOffset > it.size / 2 } == true) 1 else 0 } }
    LaunchedEffect(list) { snapshotFlow { selected }.distinctUntilChanged().collect { options.getOrNull(it)?.let(onPick) } }
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp)) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(start = 20.dp, end = 20.dp, bottom = 20.dp).testTag("group-wheel"),
            verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Box(Modifier.size(10.dp).clip(CircleShape).background(style.dot))
                Text(s("clientGroups.${field.group}"), Modifier.weight(1f).padding(start = 9.dp), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                Text(s("registration.done"), Modifier.clip(CircleShape).clickable(onClick = onDismiss).padding(start = 12.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
                    color = Green, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            }
            Text(s(field.hint), Modifier.offset(y = (-6).dp), color = Muted, fontSize = 13.sp)
            Box(Modifier.fillMaxWidth().height(row * 5)) {
                Box(Modifier.align(Alignment.Center).fillMaxWidth().height(row).clip(RoundedCornerShape(14.dp)).background(Soft))
                LazyColumn(Modifier.fillMaxSize()
                    .graphicsLayer { compositingStrategy = CompositingStrategy.Offscreen }
                    .drawWithContent {
                        drawContent()
                        drawRect(Brush.verticalGradient(0f to Color.Transparent, .35f to Color.Black, .65f to Color.Black, 1f to Color.Transparent), blendMode = BlendMode.DstIn)
                    }.testTag("wheel"),
                    state = list, contentPadding = PaddingValues(vertical = row * 2), flingBehavior = rememberSnapFlingBehavior(list)) {
                    itemsIndexed(options) { index, option ->
                        val chosen = index == selected
                        Text(plural(if (field.visits) "visit" else "day", option), Modifier.fillMaxWidth().height(row).clickable {
                            scope.launch { list.animateScrollToItem(index) }
                        }.wrapContentHeight(Alignment.CenterVertically).testTag("wheel-$option"),
                            color = if (chosen) Ink else Faint, fontSize = 20.sp, fontWeight = if (chosen) FontWeight.Bold else FontWeight.Medium, textAlign = TextAlign.Center)
                    }
                }
            }
            Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color(0xFFF6F9F8)).padding(horizontal = 16.dp, vertical = 13.dp),
                verticalAlignment = Alignment.CenterVertically) {
                Text(s("clientGroups.inGroup"), Modifier.weight(1f), color = Color(0xFF5B646D), fontSize = 13.5.sp)
                Text(count?.let { plural("client", it) } ?: "—", color = style.text, fontSize = 15.sp, fontWeight = FontWeight.Bold)
            }
            error?.let { Text(it, Modifier.offset(y = (-6).dp), color = ErrorText, fontSize = 12.5.sp) }
        }
    }
}
