package kz.masterapp.android

import kz.masterapp.android.features.subscription.PremiumBadge
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size

import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ModalBottomSheet
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.core.Client
import kz.masterapp.core.ClientDiscount
import kz.masterapp.core.VisitDiscount
import kz.masterapp.core.money
import kz.masterapp.core.today

/** The one discount mark used across the app: a price tag in warm orange. */
val DiscountFill = Color(0xFFFFF1E6)
val DiscountText = Color(0xFFB4531A)
private val Secondary = Color(0xFF7B848D)
private val Faint = Color(0xFF9AA2AA)
private val Pale = Color(0xFFA9D8C6)
private val ErrorText = Color(0xFFB0532F)

/** "−10%" or "−2 000 ₸". */
fun discountBadge(kind: String, value: Long) = if (kind == "percent") "−$value%" else "−" + money(value)
fun ClientDiscount.badge() = discountBadge(kind, value)

/** Price tag icon from the design (16×16 grid). */
@Composable fun PriceTagIcon(modifier: Modifier = Modifier, size: Dp = 11.dp, color: Color = DiscountText) {
    Canvas(modifier.size(size)) {
        val s = this.size.minDimension / 16f
        val path = Path().apply {
            moveTo(2.5f * s, 8.6f * s); lineTo(2.5f * s, 3.3f * s)
            quadraticTo(2.5f * s, 2.5f * s, 3.3f * s, 2.5f * s); lineTo(8.6f * s, 2.5f * s); lineTo(13.6f * s, 7.5f * s)
            quadraticTo(14.4f * s, 8.3f * s, 13.6f * s, 9.1f * s); lineTo(9.5f * s, 13.2f * s)
            quadraticTo(8.7f * s, 14f * s, 7.9f * s, 13.2f * s); close()
        }
        drawPath(path, color, style = Stroke(1.7f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
        drawCircle(color, 1f * s, Offset(5.6f * s, 5.6f * s))
    }
}

@Composable fun DiscountBadge(text: String, modifier: Modifier = Modifier) {
    Row(modifier.clip(CircleShape).background(DiscountFill).padding(horizontal = 8.dp, vertical = 3.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp), verticalAlignment = Alignment.CenterVertically) {
        PriceTagIcon()
        Text(text, color = DiscountText, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

/** Percent / amount editor shared by the client's discount and a one-off visit discount. */
@Composable fun DiscountValueEditor(isPercent: Boolean, onPercentMode: (Boolean) -> Unit, percent: Int?, onPercent: (Int?) -> Unit,
                                            amount: String, onAmount: (String) -> Unit, maxAmountMinor: Long? = null, amountLabel: Boolean = true) {
    var other by remember { mutableStateOf(percent != null && percent !in listOf(5, 10, 15, 20)) }
    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(12.dp)).background(Soft).padding(3.dp)) {
            listOf(true to "discount.percentTab", false to "discount.amountTab").forEach { (mode, key) ->
                Text(s(key), Modifier.weight(1f).clip(RoundedCornerShape(10.dp)).background(if (isPercent == mode) Color.White else Color.Transparent)
                    .clickable { onPercentMode(mode) }.padding(vertical = 8.dp).testTag("discount-mode-$mode"),
                    color = Ink, fontSize = 13.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            }
        }
        if (isPercent) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                listOf(5, 10, 15, 20).forEach { value -> Chip("$value%", !other && percent == value, Modifier.weight(1f).testTag("discount-$value")) { other = false; onPercent(value) } }
                Chip(s("discount.other"), other, Modifier.weight(1f).testTag("discount-other")) { other = true; onPercent(null) }
            }
            if (other) InputBox(percent?.toString() ?: "", { onPercent(it.filter(Char::isDigit).take(3).toIntOrNull()?.coerceAtMost(100)) }, s("discount.percentPlaceholder"), "%", "discount-percent")
        } else {
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                if (amountLabel) Text(s("discount.amountLabel"), color = Secondary, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
                InputBox(amount, { onAmount(grouped(it)) }, "0", "₸", "discount-amount")
                maxAmountMinor?.let { Text(s("discount.maxHint", money(it)), color = Faint, fontSize = 12.sp) }
            }
        }
    }
}

/** "15000" → "15 000". */
fun groupedAmount(text: String) = grouped(text)
private fun grouped(text: String): String {
    val value = text.filter(Char::isDigit).take(8).trimStart('0').toLongOrNull() ?: return ""
    return "%,d".format(java.util.Locale.US, value).replace(',', ' ')
}
private fun amountMinor(text: String) = text.filter(Char::isDigit).toLongOrNull()?.times(100)

@Composable private fun Chip(label: String, selected: Boolean, modifier: Modifier, onClick: () -> Unit) {
    Text(label, modifier.clip(RoundedCornerShape(12.dp)).background(if (selected) Ink else Soft).clickable(onClick = onClick).padding(vertical = 10.dp),
        color = if (selected) Color.White else Ink, fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 1)
}

@Composable private fun InputBox(value: String, onValue: (String) -> Unit, placeholder: String, suffix: String, tag: String) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(Soft).padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically) {
        BasicTextField(value, onValue, Modifier.weight(1f).testTag(tag), singleLine = true,
            textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold), cursorBrush = SolidColor(Green),
            keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
            decorationBox = { input -> Box { if (value.isEmpty()) Text(placeholder, color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); input() } })
        Text(suffix, color = Secondary, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
    }
}

@Composable private fun SheetPill(label: String, foreground: Color, background: Color, modifier: Modifier, enabled: Boolean = true, onClick: () -> Unit) {
    Text(label, modifier.clip(CircleShape).background(background).clickable(enabled = enabled, onClick = onClick).padding(vertical = 15.dp),
        color = foreground, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun DiscountSheetFrame(tag: String, onDismiss: () -> Unit, content: @Composable () -> Unit) {
    ModalBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = Color.White, shape = RoundedCornerShape(topStart = 28.dp, topEnd = 28.dp),
        dragHandle = { Box(Modifier.padding(top = 10.dp, bottom = 16.dp).size(38.dp, 5.dp).clip(CircleShape).background(Color(0xFFDFE5E2))) }) {
        Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).navigationBarsPadding().imePadding()
            .padding(start = 20.dp, end = 20.dp, bottom = 24.dp).testTag(tag)) { content() }
    }
}

/** "Персональная скидка": create, edit or remove the client's discount. */
@Composable fun ClientDiscountSheet(client: Client, busy: Boolean, onSave: (ClientDiscount?) -> Unit, onDismiss: () -> Unit) {
    val current = client.discount
    var isPercent by remember { mutableStateOf(current?.isPercent ?: true) }
    var percentValue by remember { mutableStateOf<Int?>(if (current?.isPercent == true) current.value.toInt() else 10) }
    var amount by remember { mutableStateOf(if (current?.isPercent == false) grouped((current.value / 100).toString()) else "") }
    var note by remember { mutableStateOf(current?.note ?: "") }
    var confirmRemove by remember { mutableStateOf(false) }
    val draft = if (isPercent) percentValue?.takeIf { it in 1..100 }?.let { ClientDiscount("percent", it.toLong(), note.trim()) }
        else amountMinor(amount)?.takeIf { it in 100..1_000_000_000 }?.let { ClientDiscount("amount", it, note.trim()) }
    DiscountSheetFrame("client-discount-sheet", { if (!busy) onDismiss() }) {
        Text(s("discount.title"), color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        Text(client.name, Modifier.padding(top = 3.dp), color = Secondary, fontSize = 13.sp)
        Box(Modifier.padding(top = 18.dp)) {
            DiscountValueEditor(isPercent, { isPercent = it }, percentValue, { percentValue = it }, amount, { amount = it })
        }
        Column(Modifier.padding(top = 14.dp).fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(Soft)
            .padding(start = 16.dp, end = 16.dp, top = 10.dp, bottom = 11.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Text(s("discount.comment"), color = Secondary, fontSize = 11.5.sp, fontWeight = FontWeight.Medium)
            BasicTextField(note, { note = it.take(200) }, Modifier.fillMaxWidth().testTag("discount-note"), singleLine = true,
                textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold), cursorBrush = SolidColor(Green),
                decorationBox = { input -> Box { if (note.isEmpty()) Text(s("discount.commentPlaceholder"), color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); input() } })
        }
        Text(s("discount.caption"), Modifier.padding(top = 12.dp), color = Secondary, fontSize = 12.5.sp, lineHeight = 18.sp)
        Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SheetPill(s("discount.cancel"), Color(0xFF5B646D), Soft, Modifier.weight(1f)) { if (!busy) onDismiss() }
            SheetPill(s("discount.save"), Color.White, if (draft == null) Pale else Green, Modifier.weight(1f).testTag("discount-save"), draft != null && !busy) {
                onSave(draft)
            }
        }
        if (current != null) Text(s("discount.remove"), Modifier.fillMaxWidth().padding(top = 14.dp).clickable(enabled = !busy) { confirmRemove = true }
            .padding(vertical = 6.dp).testTag("discount-remove"), color = ErrorText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
    }
    if (confirmRemove) Confirm(s("discount.removeTitle"), s("discount.removeBody"), s("discount.removeYes"), { confirmRemove = false }) {
        confirmRemove = false; onSave(null)
    }
}

/** "Скидка для визита": the client's discount, none, or a one-off one for this booking only. */
@Composable fun VisitDiscountSheet(personal: ClientDiscount?, totalMinor: Long, current: VisitDiscount?, onDismiss: () -> Unit,
                                   promotions: List<kz.masterapp.core.Promotion> = emptyList(),
                                   /** Without Premium the client's own discount and promotions are shown locked and call [onLocked]. */
                                   locked: Boolean = false, onLocked: () -> Unit = {},
                                   onApply: (VisitDiscount?) -> Unit) {
    // "promotion:<id>" for a promotion.
    var option by remember { mutableStateOf(current?.let { if (it.source == "promotion") "promotion:${it.promotion!!.id}" else it.source } ?: "none") }
    val custom = current?.takeIf { it.source == "custom" }?.discount
    var isPercent by remember { mutableStateOf(custom?.isPercent ?: true) }
    var percentValue by remember { mutableStateOf<Int?>(if (custom?.isPercent == true) custom.value.toInt() else 10) }
    var amount by remember { mutableStateOf(if (custom?.isPercent == false) grouped((custom.value / 100).toString()) else "") }
    val tooMuch = !isPercent && (amountMinor(amount) ?: 0) > totalMinor
    val customDiscount = if (isPercent) percentValue?.takeIf { it in 1..100 }?.let { ClientDiscount("percent", it.toLong()) }
        else amountMinor(amount)?.takeIf { it in 100..totalMinor }?.let { ClientDiscount("amount", it) }
    // null: nothing valid to apply yet; Some(null): no discount.
    val choice: Result<VisitDiscount?>? = when {
        option == "personal" -> personal?.let { Result.success(VisitDiscount("personal", it)) }
        option == "custom" -> customDiscount?.let { Result.success(VisitDiscount("custom", it)) }
        option.startsWith("promotion:") -> promotions.firstOrNull { "promotion:${it.id}" == option }?.let { Result.success(VisitDiscount.promotion(it)) }
        else -> Result.success(null)
    }
    DiscountSheetFrame("visit-discount-sheet", onDismiss) {
        Text(s("discount.visitTitle"), color = Ink, fontSize = 19.sp, fontWeight = FontWeight.Bold)
        Text(s("discount.visitSubtitle", money(totalMinor)), Modifier.padding(top = 3.dp), color = Secondary, fontSize = 13.sp)
        Column(Modifier.padding(top = 18.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            val best = VisitDiscount.best(personal, promotions, totalMinor)
            promotions.forEach { promotion ->
                val key = "promotion:${promotion.id}"
                OptionRow(key, option, s("promotions.option", promotion.discount.badge()), s("promotions.optionHint", promotion.name, promotionDay(promotion.endsOn)),
                    "−" + money(promotion.discount.amountOf(totalMinor)), better = !locked && personal != null && best?.promotion?.id == promotion.id,
                    premium = locked) { if (locked) onLocked() else option = key }
            }
            personal?.let { OptionRow("personal", option, s("discount.personalOption", it.badge()), it.note.takeIf(String::isNotBlank), "−" + money(it.amountOf(totalMinor)),
                premium = locked) { if (locked) onLocked() else option = "personal" } }
            OptionRow("none", option, s("discount.noDiscount"), null, money(0)) { option = "none" }
            OptionRow("custom", option, s("discount.custom"), if (option == "custom") null else s("discount.customHint"),
                if (option == "custom") customDiscount?.let { "−" + money(it.amountOf(totalMinor)) } else null) { option = "custom" }
            if (option == "custom") {
                DiscountValueEditor(isPercent, { isPercent = it }, percentValue, { percentValue = it }, amount, { amount = it }, totalMinor, amountLabel = false)
                if (tooMuch) Text(s("discount.tooMuch"), color = ErrorText, fontSize = 12.5.sp)
            }
        }
        Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            SheetPill(s("discount.cancel"), Color(0xFF5B646D), Soft, Modifier.weight(1f), onClick = onDismiss)
            SheetPill(s("discount.apply"), Color.White, if (choice == null) Pale else Green, Modifier.weight(1f).testTag("visit-discount-apply"), choice != null) {
                choice?.getOrNull().let { onApply(it) }; onDismiss()
            }
        }
    }
}

@Composable private fun OptionRow(value: String, selected: String, title: String, subtitle: String?, amount: String?, better: Boolean = false,
                                   premium: Boolean = false, onClick: () -> Unit) {
    val on = value == selected
    val shape = RoundedCornerShape(16.dp)
    Row(Modifier.fillMaxWidth().clip(shape).background(if (on) Color(0xFFF2FAF6) else Soft).border(1.5.dp, if (on) Green else Color.Transparent, shape)
        .clickable(onClick = onClick).padding(horizontal = 8.dp, vertical = 6.dp).testTag("visit-discount-$value"), verticalAlignment = Alignment.CenterVertically) {
        RadioButton(on, onClick, colors = RadioButtonDefaults.colors(selectedColor = Green))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                Text(title, color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
                if (better) Text(s("promotions.better"), Modifier.clip(CircleShape).background(Mint).padding(horizontal = 7.dp, vertical = 2.dp),
                    color = Color(0xFF0B7A58), fontSize = 10.5.sp, fontWeight = FontWeight.Bold)
            }
            subtitle?.let { Text(it, color = Secondary, fontSize = 12.5.sp) }
        }
        Spacer(Modifier.size(8.dp))
        if (premium) PremiumBadge(Modifier.padding(end = 8.dp))
        else amount?.let { Text(it, Modifier.padding(end = 8.dp), color = if (value == "none") Secondary else DiscountText, fontSize = 14.sp, fontWeight = FontWeight.SemiBold) }
    }
}

/** "30 ноября" for a "YYYY-MM-DD" day. */
@Composable fun promotionDay(day: String): String =
    java.time.LocalDate.parse(day).format(java.time.format.DateTimeFormatter.ofPattern("d MMMM", java.util.Locale.forLanguageTag(LocalLanguage.current)))

/** "1–30 ноября", "24 декабря – 5 января", with the year when it isn't this one (or [year]). */
@Composable fun promotionRange(startsOn: String, endsOn: String, year: Boolean = false): String {
    val locale = java.util.Locale.forLanguageTag(LocalLanguage.current)
    val start = java.time.LocalDate.parse(startsOn); val end = java.time.LocalDate.parse(endsOn)
    val withYear = year || end.year != today().year
    val tail = end.format(java.time.format.DateTimeFormatter.ofPattern(if (withYear) "d MMMM yyyy" else "d MMMM", locale))
    return when {
        start == end -> tail
        start.year == end.year && start.month == end.month -> "${start.dayOfMonth}–$tail"
        else -> start.format(java.time.format.DateTimeFormatter.ofPattern("d MMMM", locale)) + " – " + tail
    }
}
