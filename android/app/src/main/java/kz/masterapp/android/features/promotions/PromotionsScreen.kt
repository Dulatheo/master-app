package kz.masterapp.android.features.promotions

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.CalendarMonth
import androidx.compose.material.icons.rounded.Check
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DateRangePicker
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDateRangePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kz.masterapp.android.*
import kz.masterapp.core.Promotion
import kz.masterapp.core.PromotionInput
import kz.masterapp.core.today
import java.time.LocalDate
import java.time.ZoneOffset

private val Secondary = Color(0xFF7B848D)
private val Faint = Color(0xFF9AA2AA)

/** "Акции" (More → Акции): running, planned and finished promotions; "+" opens the editor. */
@Composable fun PromotionsScreen(dependencies: AppDependencies) {
    val vm = promotionsViewModel(dependencies)
    val router = dependencies.router
    BackHandler { router.promotionsScreen = false }
    LaunchedEffect(Unit) { vm.load() }
    var editing by remember { mutableStateOf<Promotion?>(null) }
    var creating by remember { mutableStateOf(false) }
    var showFinished by remember { mutableStateOf(false) }
    val today = vm.today
    val subscription = dependencies.subscription
    fun create() { if (subscription.isLocked) router.openPaywall() else creating = true }
    // The editor is a dialog over the paywall's window: it closes first.
    val locked = { creating = false; editing = null; router.openPaywall() }
    Column(Modifier.fillMaxSize().background(Soft).testTag("promotions")) {
        PageTop(s("promotions.title"), { router.promotionsScreen = false }) {
            ToolbarAction(Icons.Rounded.Add, s("promotions.new")) { create() }
        }
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            if (vm.isEmpty) Column(Modifier.padding(top = 8.dp).fillMaxWidth().dashedBorder(Color(0xFFCFDAD5), 22.dp)
                .padding(horizontal = 20.dp, vertical = 30.dp).testTag("promotions-empty"), horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Box(Modifier.size(52.dp).clip(RoundedCornerShape(16.dp)).background(DiscountFill), contentAlignment = Alignment.Center) { PriceTagIcon(size = 26.dp) }
                Text(s("promotions.emptyTitle"), Modifier.padding(top = 6.dp), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                Text(s("promotions.emptyHint"), color = Secondary, fontSize = 13.sp, textAlign = TextAlign.Center)
                Text(s("promotions.create"), Modifier.padding(top = 10.dp).clip(CircleShape).background(Mint).clickable { create() }
                    .padding(horizontal = 16.dp, vertical = 10.dp), color = Color(0xFF0B7A58), fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            } else {
                Section(s("promotions.active"), vm.items("active"), today) { editing = it }
                Section(s("promotions.planned"), vm.items("planned"), today) { editing = it }
                val finished = vm.items("finished").reversed()
                if (finished.isNotEmpty()) {
                    Row(Modifier.fillMaxWidth().clickable { showFinished = !showFinished }.padding(start = 4.dp, end = 4.dp, top = 10.dp).testTag("promotions-finished"),
                        verticalAlignment = Alignment.CenterVertically) {
                        Text(s("promotions.finished"), Modifier.weight(1f), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
                        Text(if (showFinished) s("promotions.collapse") + " ˄" else "${finished.size} ˅", color = Secondary, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                    }
                    if (showFinished) finished.forEach { PromotionCard(it, today) { editing = it } }
                }
            }
        }
    }
    if (creating) PromotionEditor(vm, null, subscription.isLocked, locked) { creating = false }
    editing?.let { PromotionEditor(vm, it, subscription.isLocked, locked) { editing = null } }
}

@Composable private fun Section(title: String, items: List<Promotion>, today: String, open: (Promotion) -> Unit) {
    if (items.isEmpty()) return
    Text(title, Modifier.padding(start = 4.dp, top = 10.dp), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)
    items.forEach { PromotionCard(it, today) { open(it) } }
}

@Composable private fun PromotionCard(promotion: Promotion, today: String, onClick: () -> Unit) {
    val status = promotion.status(today)
    val badge = promotion.discount.badge()
    val finished = status == "finished"
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).clickable(onClick = onClick)
        .padding(horizontal = 14.dp, vertical = 13.dp).testTag("promotion-${promotion.id}"), horizontalArrangement = Arrangement.spacedBy(14.dp),
        verticalAlignment = Alignment.CenterVertically) {
        // The figure shrinks with its length so it always fits on one line.
        Box(Modifier.size(64.dp, 52.dp).clip(RoundedCornerShape(16.dp)).background(if (finished) Color(0xFFF1F3F5) else DiscountFill), contentAlignment = Alignment.Center) {
            Text(badge, color = if (finished) Faint else DiscountText, fontSize = if (badge.length <= 4) 17.sp else if (badge.length <= 6) 14.sp else 12.sp,
                fontWeight = FontWeight.ExtraBold, maxLines = 1)
        }
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(promotion.name, Modifier.weight(1f), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val (label, fill, text) = when (status) {
                    "active" -> Triple(s("promotions.statusActive"), Mint, Color(0xFF0B7A58))
                    "planned" -> Triple(s("promotions.statusFrom", promotionDay(promotion.startsOn)), Color(0xFFE6EFFB), Color(0xFF2F6FBF))
                    else -> Triple(s("promotions.statusFinished"), Color(0xFFF1F3F5), Secondary)
                }
                Text(label, Modifier.clip(CircleShape).background(fill).padding(horizontal = 8.dp, vertical = 3.dp), color = text, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
            }
            Text(s("promotions.onAll", badge), color = Secondary, fontSize = 13.sp)
            Text(promotionRange(promotion.startsOn, promotion.endsOn), color = Faint, fontSize = 12.sp)
        }
    }
}

/** "Новая акция" / "Акция": name, discount, period and audience; editing adds "Завершить" and "Удалить". */
@Composable private fun PromotionEditor(vm: PromotionsViewModel, promotion: Promotion?, locked: Boolean, onLocked: () -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf(promotion?.name ?: "") }
    var isPercent by remember { mutableStateOf(promotion?.kind != "amount") }
    var percent by remember { mutableStateOf<Int?>(if (promotion?.kind == "percent") promotion.value.toInt() else 15) }
    var amount by remember { mutableStateOf(if (promotion?.kind == "amount") groupedAmount((promotion.value / 100).toString()) else "") }
    var startsOn by remember { mutableStateOf(promotion?.startsOn ?: today().toString()) }
    var endsOn by remember { mutableStateOf(promotion?.endsOn ?: today().plusDays(29).toString()) }
    var picking by remember { mutableStateOf(false) }
    var confirmStop by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val value = if (isPercent) percent?.takeIf { it in 1..100 }?.toLong() else amount.filter(Char::isDigit).toLongOrNull()?.takeIf { it in 1..10_000_000 }?.times(100)
    val input = if (name.isNotBlank() && value != null) PromotionInput(name.trim(), if (isPercent) "percent" else "amount", value, startsOn, endsOn) else null
    val days = java.time.temporal.ChronoUnit.DAYS.between(LocalDate.parse(startsOn), LocalDate.parse(endsOn)).toInt() + 1
    Dialog({ if (!vm.busy) onDismiss() }, DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize(), color = Soft) {
            Column(Modifier.safeDrawingPadding().imePadding().testTag("promotion-editor")) {
                PageTop(s(if (promotion == null) "promotions.new" else "promotions.edit"), { if (!vm.busy) onDismiss() })
                Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(horizontal = 16.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Title(s("promotions.name"))
                    BasicTextField(name, { name = it.take(80) }, Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White)
                        .padding(horizontal = 16.dp, vertical = 14.dp).testTag("promotion-name"), singleLine = true,
                        textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold), cursorBrush = SolidColor(Green),
                        decorationBox = { field -> Box { if (name.isEmpty()) Text(s("promotions.namePlaceholder"), color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); field() } })
                    Title(s("promotions.discount"), Modifier.padding(top = 8.dp))
                    Box(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(16.dp)) {
                        DiscountValueEditor(isPercent, { isPercent = it }, percent, { percent = it }, amount, { amount = it })
                    }
                    Title(s("promotions.period"), Modifier.padding(top = 8.dp))
                    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White).clickable { picking = true }
                        .padding(horizontal = 16.dp, vertical = 12.dp).testTag("promotion-period"), horizontalArrangement = Arrangement.spacedBy(12.dp),
                        verticalAlignment = Alignment.CenterVertically) {
                        Icon(Icons.Rounded.CalendarMonth, null, tint = Green)
                        Column(Modifier.weight(1f)) {
                            Text(s("promotions.range"), color = Secondary, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
                            Text(promotionRange(startsOn, endsOn, year = true), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                        }
                        Text(plural("day", days), color = Secondary, fontSize = 13.sp)
                        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Faint)
                    }
                    Text(s("promotions.periodHint"), Modifier.padding(horizontal = 4.dp), color = Secondary, fontSize = 12.sp)
                    Title(s("promotions.audience"), Modifier.padding(top = 8.dp))
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Color.White).padding(horizontal = 16.dp)) {
                        Row(Modifier.fillMaxWidth().padding(vertical = 13.dp), verticalAlignment = Alignment.CenterVertically) {
                            Text(s("promotions.allClients"), Modifier.weight(1f), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Medium)
                            Icon(Icons.Rounded.Check, null, Modifier.size(18.dp), tint = Green)
                        }
                        HorizontalDivider(color = Color(0xFFEEF2F0))
                        Text(s("promotions.groupsSoon"), Modifier.padding(vertical = 13.dp), color = Color(0xFFB8C0C6), fontSize = 15.sp)
                    }
                    Text(s("promotions.noStacking") + if (promotion == null) "" else " " + s("promotions.noRewrite"), Modifier.padding(horizontal = 4.dp, vertical = 4.dp),
                        color = Secondary, fontSize = 12.5.sp, lineHeight = 18.sp)
                    if (promotion != null) {
                        if (!promotion.stopped) Text(s("promotions.stop"), Modifier.padding(top = 12.dp).fillMaxWidth().clip(CircleShape).background(Color.White)
                            .clickable(enabled = !vm.busy) { confirmStop = true }.padding(vertical = 14.dp).testTag("promotion-stop"),
                            color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                        Text(s("promotions.delete"), Modifier.fillMaxWidth().clickable(enabled = !vm.busy) { confirmDelete = true }.padding(vertical = 12.dp).testTag("promotion-delete"),
                            color = Color(0xFFB0532F), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
                    }
                    Spacer(Modifier.height(12.dp))
                }
                Surface(color = Color.White) {
                    Box(Modifier.padding(16.dp).testTag("promotion-save")) {
                        Action(s("promotions.save"), input != null && !vm.busy) {
                            if (locked) onLocked() else vm.save(promotion?.id, input!!, onDismiss)
                        }
                    }
                }
            }
        }
    }
    if (picking) PeriodPicker(startsOn, endsOn, { picking = false }) { from, to -> startsOn = from; endsOn = to; picking = false }
    if (confirmStop) Confirm(s("promotions.stopTitle"), s("promotions.stopBody"), s("promotions.stop"), { confirmStop = false }) {
        confirmStop = false; vm.stop(promotion!!.id, onDismiss)
    }
    if (confirmDelete) Confirm(s("promotions.deleteTitle"), s("promotions.deleteBody"), s("promotions.delete"), { confirmDelete = false }) {
        confirmDelete = false; vm.delete(promotion!!.id, onDismiss)
    }
}

@Composable private fun Title(text: String, modifier: Modifier = Modifier) =
    Text(text, modifier.padding(horizontal = 4.dp), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold)

/** The platform's range calendar: first tap the start, second the end. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun PeriodPicker(startsOn: String, endsOn: String, onDismiss: () -> Unit, onPick: (String, String) -> Unit) {
    fun millis(day: String) = LocalDate.parse(day).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    fun day(millis: Long) = java.time.Instant.ofEpochMilli(millis).atZone(ZoneOffset.UTC).toLocalDate().toString()
    val picker = rememberDateRangePickerState(initialSelectedStartDateMillis = millis(startsOn), initialSelectedEndDateMillis = millis(endsOn))
    DatePickerDialog(onDismissRequest = onDismiss, confirmButton = {
        TextButton({ onPick(day(picker.selectedStartDateMillis!!), day(picker.selectedEndDateMillis!!)) },
            enabled = picker.selectedStartDateMillis != null && picker.selectedEndDateMillis != null) { Text(s("promotions.done")) }
    }, dismissButton = { TextButton(onDismiss) { Text(s("promotions.cancel")) } }) {
        DateRangePicker(picker, Modifier.height(520.dp), title = { Text(s("promotions.pickTitle"), Modifier.padding(start = 24.dp, top = 16.dp)) })
    }
}
