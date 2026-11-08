package kz.masterapp.android.features.expenses

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.OffsetMapping
import androidx.compose.ui.text.input.TransformedText
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.*
import kz.masterapp.core.*
import java.time.Instant
import java.time.LocalDate
import java.time.YearMonth
import java.time.ZoneOffset
import java.time.format.DateTimeFormatter
import java.util.Locale

private val Secondary = Color(0xFF7B848D)
private val Faint = Color(0xFF9AA2AA)
private val Stripe = Color(0xFFE6ECEA)
private val Danger = Color(0xFFC0603A)

/** The design's icon and colors of a category: icon and bar, circle and selected chip, text on the circle. */
private data class CategoryStyle(val icon: ImageVector, val fg: Color, val bg: Color, val text: Color)

private fun styleOf(category: String) = when (category) {
    "materials" -> CategoryStyle(Icons.Rounded.Brush, Color(0xFFD0427A), Color(0xFFFCE7EF), Color(0xFFB0305F))
    "rent" -> CategoryStyle(Icons.Rounded.Storefront, Color(0xFF5160D6), Color(0xFFEAECFC), Color(0xFF3F4CC0))
    "advertising" -> CategoryStyle(Icons.Rounded.Campaign, Color(0xFFB07D00), Color(0xFFFBF1D0), Color(0xFF8A6200))
    "education" -> CategoryStyle(Icons.Rounded.School, Color(0xFF1D7FC4), Color(0xFFE2F0FA), Color(0xFF14679F))
    "tools" -> CategoryStyle(Icons.Rounded.Handyman, Color(0xFF9A48C9), Color(0xFFF3E6FA), Color(0xFF7D33A8))
    "transport" -> CategoryStyle(Icons.Rounded.DirectionsCar, Color(0xFFD0621F), Color(0xFFFDEADB), Color(0xFFAD4C12))
    else -> CategoryStyle(Icons.Rounded.MoreHoriz, Color(0xFF66737E), Color(0xFFEDF0F2), Color(0xFF4F5B66))
}

@Composable private fun categoryTitle(category: String) = s("expenses.category.$category")

@Composable private fun locale() = Locale.forLanguageTag(LocalLanguage.current)

/** "November 2026". */
@Composable private fun monthTitle(month: String): String {
    val locale = locale()
    return YearMonth.parse(month).format(DateTimeFormatter.ofPattern("LLLL yyyy", locale)).replaceFirstChar { it.titlecase(locale) }
}

/** "November 3". */
@Composable private fun dayTitle(day: String) = LocalDate.parse(day).format(DateTimeFormatter.ofPattern("d MMMM", locale()))

@Composable private fun dayHeader(day: String, today: String) = when (day) {
    today -> s("expenses.today")
    LocalDate.parse(today).minusDays(1).toString() -> s("expenses.yesterday")
    else -> dayTitle(day)
}

@Composable private fun dateRow(day: String, today: String) = when (day) {
    today -> s("expenses.todayDate", dayTitle(day))
    LocalDate.parse(today).minusDays(1).toString() -> s("expenses.yesterdayDate", dayTitle(day))
    else -> dayTitle(day)
}

/** Expenses (More → Expenses): one month's total, its split by category and the expenses by day. */
@Composable fun ExpensesScreen(dependencies: AppDependencies) {
    val vm = expensesViewModel(dependencies)
    val router = dependencies.router
    BackHandler { router.expensesScreen = false }
    LaunchedEffect(Unit) { vm.open(router.expensesMonth) }
    var editing by remember { mutableStateOf<Expense?>(null) }
    var creating by remember { mutableStateOf(false) }
    Box(Modifier.fillMaxSize().background(Soft).testTag("expenses")) {
        Column(Modifier.fillMaxSize()) {
            PageTop(s("expenses.title"), { router.expensesScreen = false })
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 96.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp)) {
                MonthSwitcher(vm)
                when {
                    vm.phase == "loading" -> Skeleton()
                    vm.phase == "failed" -> Failure { vm.load() }
                    vm.isEmpty -> Empty { creating = true }
                    else -> {
                        Summary(vm)
                        val today = vm.page?.today ?: vm.today
                        vm.days.forEach { day -> DaySection(day, today, vm.highlighted) { editing = it } }
                    }
                }
            }
        }
        if (vm.phase == "loaded" && !vm.isEmpty) ExtendedFloatingActionButton(
            text = { Text(s("expenses.add"), fontWeight = FontWeight.Bold) }, icon = { Icon(Icons.Rounded.Add, null) },
            onClick = { creating = true }, containerColor = Green, contentColor = Color.White,
            modifier = Modifier.align(Alignment.BottomEnd).navigationBarsPadding().padding(16.dp).testTag("expense-add"))
    }
    if (creating) ExpenseSheet(vm, null) { creating = false }
    editing?.let { ExpenseSheet(vm, it) { editing = null } }
}

@Composable private fun MonthSwitcher(vm: ExpensesViewModel) {
    Row(Modifier.fillMaxWidth().clip(CircleShape).background(Color.White).padding(4.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton({ vm.shift(-1) }, Modifier.size(40.dp).clip(CircleShape).background(Soft).testTag("expenses-previous")) {
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, s("expenses.previousMonth"), tint = Ink)
        }
        Text(monthTitle(vm.shownMonth), Modifier.weight(1f), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        IconButton({ vm.shift(1) }, Modifier.size(40.dp).testTag("expenses-next"), enabled = vm.canGoForward) {
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, s("expenses.nextMonth"), tint = if (vm.canGoForward) Ink else Chevron)
        }
    }
}

@Composable private fun Summary(vm: ExpensesViewModel) {
    val page = vm.page ?: return
    val shares = vm.shares
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(18.dp).testTag("expenses-summary"),
        verticalArrangement = Arrangement.spacedBy(12.dp)) {
        Text(s("expenses.spentMonth").uppercase(locale()), color = Faint, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
        Row(verticalAlignment = Alignment.Bottom) {
            Text(money(page.totalMinor), Modifier.weight(1f), color = Ink, fontSize = 34.sp, fontWeight = FontWeight.ExtraBold, maxLines = 1)
            Text(plural("expense", page.items.size), color = Secondary, fontSize = 14.sp)
        }
        Row(Modifier.fillMaxWidth().height(10.dp).clip(CircleShape), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            shares.forEach { share ->
                Box(Modifier.weight(share.totalMinor.toFloat().coerceAtLeast(page.totalMinor / 100f)).fillMaxHeight().background(styleOf(share.category).fg))
            }
        }
        shares.forEach { share ->
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                CategoryIcon(share.category, 30)
                Text(categoryTitle(share.category), Modifier.weight(1f), color = Ink, fontSize = 15.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(money(share.totalMinor), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1)
                Text("${share.percent}%", Modifier.width(40.dp), color = Faint, fontSize = 14.sp, textAlign = TextAlign.End)
            }
        }
    }
}

@Composable private fun DaySection(day: ExpenseDay, today: String, highlighted: String?, open: (Expense) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(Modifier.padding(start = 6.dp, end = 6.dp, top = 10.dp), verticalAlignment = Alignment.CenterVertically) {
            Text(dayHeader(day.day, today), Modifier.weight(1f), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
            Text(money(day.totalMinor), color = Faint, fontSize = 14.sp)
        }
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White)) {
            day.items.forEachIndexed { index, item ->
                if (index > 0) HorizontalDivider(Modifier.padding(start = 72.dp), color = Color(0xFFEEF6F3))
                Row(Modifier.fillMaxWidth().background(if (highlighted == item.id) Mint else Color.Transparent).clickable { open(item) }
                    .padding(horizontal = 14.dp, vertical = 12.dp).testTag("expense-${item.id}"),
                    horizontalArrangement = Arrangement.spacedBy(14.dp), verticalAlignment = Alignment.CenterVertically) {
                    CategoryIcon(item.category, 44)
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(categoryTitle(item.category), color = Ink, fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (item.note.isNotEmpty()) Text(item.note, color = Secondary, fontSize = 13.5.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        if (item.repeatMonthly) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            val color = if (item.stopped) Faint else Color(0xFF0B7A58)
                            Icon(if (item.stopped) Icons.Rounded.PauseCircle else Icons.Rounded.Repeat, null, Modifier.size(14.dp), tint = color)
                            Text(s(if (item.stopped) "expenses.stoppedTag" else "expenses.monthly"), color = color, fontSize = 12.5.sp, fontWeight = FontWeight.Medium)
                        }
                    }
                    Text(money(item.amountMinor), color = Ink, fontSize = 15.5.sp, fontWeight = FontWeight.Bold, maxLines = 1)
                }
            }
        }
    }
}

@Composable private fun CategoryIcon(category: String, size: Int) {
    val style = styleOf(category)
    Box(Modifier.size(size.dp).clip(CircleShape).background(style.bg), contentAlignment = Alignment.Center) {
        Icon(style.icon, null, Modifier.size((size * 0.45f).dp), tint = style.fg)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable private fun Empty(add: () -> Unit) {
    Column(Modifier.padding(top = 4.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        Column(Modifier.fillMaxWidth().dashedBorder(Color(0xFFCBD8D3), 22.dp).padding(horizontal = 22.dp, vertical = 28.dp).testTag("expenses-empty"),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.padding(bottom = 8.dp).size(64.dp).clip(RoundedCornerShape(22.dp)).background(Mint), contentAlignment = Alignment.Center) {
                Icon(Icons.Rounded.Receipt, null, Modifier.size(28.dp), tint = Green)
            }
            Text(s("expenses.emptyTitle"), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text(s("expenses.emptyHint"), color = Secondary, fontSize = 14.sp, textAlign = TextAlign.Center)
            Box(Modifier.padding(top = 10.dp)) { Action("+  " + s("expenses.add"), onClick = add) }
        }
        FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            listOf("materials", "rent", "advertising", "education").forEach { category ->
                Row(Modifier.clip(CircleShape).background(Color.White).padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Icon(styleOf(category).icon, null, Modifier.size(14.dp), tint = styleOf(category).fg)
                    Text(categoryTitle(category), color = Secondary, fontSize = 13.5.sp)
                }
            }
        }
    }
}

@Composable private fun Failure(retry: () -> Unit) {
    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(24.dp).testTag("expenses-error"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Box(Modifier.padding(bottom = 6.dp).size(60.dp).clip(CircleShape).background(Danger.copy(alpha = 0.1f)), contentAlignment = Alignment.Center) {
            Icon(Icons.Rounded.WifiOff, null, tint = Danger)
        }
        Text(s("expenses.errorTitle"), color = Ink, fontSize = 17.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(s("expenses.errorHint"), color = Secondary, fontSize = 14.sp, textAlign = TextAlign.Center)
        OutlinedButton(retry, Modifier.padding(top = 10.dp).fillMaxWidth()) { Text(s("expenses.retry"), color = Ink, fontWeight = FontWeight.SemiBold) }
    }
}

@Composable private fun Skeleton() {
    Column(verticalArrangement = Arrangement.spacedBy(12.dp), modifier = Modifier.testTag("expenses-loading")) {
        Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Color.White).padding(18.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
            Bar(140, 10); Bar(200, 30); Bar(null, 10)
            repeat(4) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    Box(Modifier.size(30.dp).clip(CircleShape).background(Stripe)); Bar(120, 12); Spacer(Modifier.weight(1f)); Bar(70, 12)
                }
            }
        }
    }
}

@Composable private fun Bar(width: Int?, height: Int) {
    Box((if (width == null) Modifier.fillMaxWidth() else Modifier.width(width.dp)).height(height.dp).clip(CircleShape).background(Stripe))
}

/** [text] cut to the server's 200 UTF-16 units without leaving half of a surrogate pair at the end. */
internal fun limitNote(text: String, max: Int = 200): String {
    if (text.length <= max) return text
    val end = if (Character.isHighSurrogate(text[max - 1])) max - 1 else max
    return text.substring(0, end)
}

/** Groups the typed digits by thousands ("18 500") while the field keeps the digits only. */
private object ThousandsTransformation : VisualTransformation {
    override fun filter(text: AnnotatedString): TransformedText {
        val digits = text.text
        val grouped = StringBuilder()
        val toTransformed = IntArray(digits.length + 1)
        digits.forEachIndexed { index, char ->
            if (index > 0 && (digits.length - index) % 3 == 0) grouped.append(' ')
            toTransformed[index] = grouped.length
            grouped.append(char)
        }
        toTransformed[digits.length] = grouped.length
        return TransformedText(AnnotatedString(grouped.toString()), object : OffsetMapping {
            override fun originalToTransformed(offset: Int) = toTransformed[offset.coerceIn(0, digits.length)]
            override fun transformedToOriginal(offset: Int) = toTransformed.indexOfFirst { it >= offset }.takeIf { it >= 0 } ?: digits.length
        })
    }
}

/** "New expense" / "Expense": amount, category, date, note and "Repeat every month"; editing adds stop and delete. */
@OptIn(ExperimentalMaterial3Api::class, ExperimentalLayoutApi::class)
@Composable private fun ExpenseSheet(vm: ExpensesViewModel, expense: Expense?, onDismiss: () -> Unit) {
    var digits by remember { mutableStateOf(expense?.let { (it.amountMinor / 100).toString() } ?: "") }
    var category by remember { mutableStateOf(expense?.category) }
    var day by remember { mutableStateOf(expense?.spentOn ?: vm.today) }
    var note by remember { mutableStateOf(expense?.note ?: "") }
    var repeats by remember { mutableStateOf(expense?.let { it.repeatMonthly && !it.stopped } ?: false) }
    var picking by remember { mutableStateOf(false) }
    var confirmStop by remember { mutableStateOf(false) }
    var confirmDelete by remember { mutableStateOf(false) }
    val focus = remember { FocusRequester() }
    val today = vm.today
    val amount = digits.toLongOrNull()
    val amountError = when { amount == null -> null; amount > 10_000_000 -> s("expenses.tooMuch"); amount == 0L -> s("expenses.zero"); else -> null }
    // A monthly expense never becomes a one-off here: switching it off keeps it stopped, so past months stay.
    val repeat = if (repeats) "monthly" else if (expense?.repeatMonthly == true) "stopped" else "none"
    val input = if (amount != null && amountError == null && category != null) ExpenseInput(amount * 100, category!!, day, note.trim(), repeat) else null
    val sheet = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    LaunchedEffect(Unit) { if (expense == null) runCatching { focus.requestFocus() } }
    ModalBottomSheet(onDismissRequest = { if (!vm.busy) onDismiss() }, sheetState = sheet, containerColor = Color.White) {
        Column(Modifier.verticalScroll(rememberScrollState()).imePadding().padding(start = 18.dp, end = 18.dp, bottom = 20.dp).testTag("expense-sheet"),
            verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(s(if (expense == null) "expenses.new" else "expenses.edit"), color = Ink, fontSize = 24.sp, fontWeight = FontWeight.Bold)
            if (expense != null && expense.repeatMonthly) {
                val stopped = expense.stopped && !repeats
                Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(if (stopped) Soft else Mint).padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    val color = if (stopped) Secondary else Color(0xFF0B7A58)
                    Icon(if (stopped) Icons.Rounded.PauseCircle else Icons.Rounded.Repeat, null, Modifier.size(18.dp), tint = color)
                    Text(if (stopped) s("expenses.stoppedSince", dayTitle(expense.stoppedOn ?: today)) else s("expenses.allMonths"),
                        color = color, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
                }
            }
            // Amount
            val amountColor = if (amountError == null) Ink else Danger
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(22.dp)).background(Soft)
                .border(1.5.dp, if (amountError == null) Color.Transparent else Danger, RoundedCornerShape(22.dp))
                .clickable { runCatching { focus.requestFocus() } }.padding(horizontal = 20.dp, vertical = 14.dp)) {
                Text(s("expenses.amount"), color = if (amountError == null) Secondary else Danger, fontSize = 13.sp)
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    BasicTextField(digits, { value -> digits = value.filter(Char::isDigit).trimStart('0').ifEmpty { if (value.contains('0')) "0" else "" }.take(9) },
                        Modifier.width(IntrinsicSize.Min).widthIn(min = 30.dp).focusRequester(focus).testTag("expense-amount"), singleLine = true,
                        textStyle = TextStyle(color = amountColor, fontSize = 44.sp, fontWeight = FontWeight.ExtraBold),
                        keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number), visualTransformation = ThousandsTransformation,
                        cursorBrush = SolidColor(Green),
                        decorationBox = { field -> Box { if (digits.isEmpty()) Text("0", color = Faint, fontSize = 44.sp, fontWeight = FontWeight.ExtraBold); field() } })
                    Text("₸", color = if (amountError == null) Faint else Danger, fontSize = 44.sp, fontWeight = FontWeight.ExtraBold)
                }
            }
            if (amountError != null) Text(amountError, Modifier.padding(horizontal = 8.dp), color = Danger, fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
            // Category
            Text(s("expenses.category"), Modifier.padding(top = 6.dp), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                expenseCategories.forEach { option ->
                    val style = styleOf(option)
                    val selected = category == option
                    FilterChip(selected, { category = option }, label = { Text(categoryTitle(option), fontSize = 15.sp, fontWeight = FontWeight.SemiBold, maxLines = 1) },
                        modifier = Modifier.testTag("expense-category-$option"),
                        leadingIcon = { Icon(if (selected) Icons.Rounded.Check else style.icon, null, Modifier.size(18.dp), tint = style.fg) },
                        shape = CircleShape,
                        colors = FilterChipDefaults.filterChipColors(containerColor = Soft, labelColor = Ink, selectedContainerColor = style.bg, selectedLabelColor = style.text),
                        border = FilterChipDefaults.filterChipBorder(enabled = true, selected = selected, borderColor = Color.Transparent,
                            selectedBorderColor = style.fg, selectedBorderWidth = 1.5.dp))
                }
            }
            // Date and note
            FieldRow(Icons.Rounded.CalendarMonth, s("expenses.date"), Modifier.clickable { picking = true }.testTag("expense-date"), {
                Text(if (repeats) s("expenses.dateMonthly", dayTitle(day)) else dateRow(day, today), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
            }) { Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Chevron) }
            FieldRow(Icons.Rounded.Description, s("expenses.note"), Modifier, {
                BasicTextField(note, { note = limitNote(it) }, Modifier.fillMaxWidth().testTag("expense-note"), singleLine = true,
                    textStyle = TextStyle(color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold), cursorBrush = SolidColor(Green),
                    decorationBox = { field -> Box { if (note.isEmpty()) Text(s("expenses.notePlaceholder"), color = Faint, fontSize = 16.sp, fontWeight = FontWeight.SemiBold); field() } })
            }) { Text("${note.length}/200", color = Faint, fontSize = 13.sp) }
            // Repeat
            Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Soft).padding(14.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
                    IconBox(Icons.Rounded.Repeat)
                    Text(s("expenses.repeat"), Modifier.weight(1f), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
                    Switch(repeats, { repeats = it }, Modifier.testTag("expense-repeat"), colors = SwitchDefaults.colors(checkedTrackColor = Green))
                }
                val hint = when {
                    expense?.repeatMonthly != true -> s("expenses.repeatHint")
                    !repeats -> s("expenses.resumeHint")
                    else -> s("expenses.nextTime", dayTitle(ExpensesViewModel.nextOccurrence(day, today)))
                }
                Text(hint, Modifier.padding(start = 58.dp), color = Secondary, fontSize = 13.5.sp)
            }
            Box(Modifier.padding(top = 6.dp).testTag("expense-save")) {
                Action(if (vm.busy) s("expenses.saving") else s("expenses.save"), input != null && !vm.busy) { vm.save(expense?.id, input!!, onDismiss) }
            }
            if (expense != null) {
                if (expense.repeatMonthly && !expense.stopped) Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                    SoftButton(s("expenses.stop"), Ink, Soft, Modifier.weight(1f).testTag("expense-stop"), !vm.busy) { confirmStop = true }
                    SoftButton(s("expenses.delete"), Danger, Danger.copy(alpha = 0.12f), Modifier.weight(1f).testTag("expense-delete"), !vm.busy) { confirmDelete = true }
                } else SoftButton(s(if (expense.repeatMonthly) "expenses.delete" else "expenses.deleteExpense"), Danger, Danger.copy(alpha = 0.12f),
                    Modifier.fillMaxWidth().testTag("expense-delete"), !vm.busy) { confirmDelete = true }
            }
        }
    }
    if (picking) ExpenseDatePicker(day, today, { picking = false }) { day = it; picking = false }
    if (confirmStop && expense != null) Confirm(s("expenses.stopTitle"), s("expenses.stopBody", expense.note.ifEmpty { categoryTitle(expense.category) }),
        s("expenses.stopConfirm"), { confirmStop = false }) { confirmStop = false; vm.stop(expense.id, onDismiss) }
    if (confirmDelete && expense != null) {
        val name = expense.note.ifEmpty { categoryTitle(expense.category) }
        val monthly = expense.repeatMonthly
        Confirm(s(if (monthly) "expenses.deleteAllTitle" else "expenses.deleteTitle"),
            if (monthly) s("expenses.deleteAllBody", name) else "${money(expense.amountMinor)} · ${categoryTitle(expense.category)}, ${dayTitle(expense.occursOn)}",
            s(if (monthly) "expenses.deleteAll" else "expenses.delete"), { confirmDelete = false }) { confirmDelete = false; vm.delete(expense.id, onDismiss) }
    }
}

@Composable private fun IconBox(icon: ImageVector) {
    Box(Modifier.size(44.dp).clip(RoundedCornerShape(14.dp)).background(Color.White), contentAlignment = Alignment.Center) {
        Icon(icon, null, Modifier.size(22.dp), tint = Green)
    }
}

@Composable private fun FieldRow(icon: ImageVector, title: String, modifier: Modifier, content: @Composable () -> Unit, trailing: @Composable () -> Unit) {
    Row(Modifier.fillMaxWidth().clip(RoundedCornerShape(20.dp)).background(Soft).then(modifier).padding(12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        IconBox(icon)
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(title, color = Secondary, fontSize = 13.sp)
            content()
        }
        trailing()
    }
}

@Composable private fun SoftButton(title: String, color: Color, fill: Color, modifier: Modifier, enabled: Boolean, onClick: () -> Unit) {
    Text(title, modifier.clip(CircleShape).background(fill).clickable(enabled = enabled, onClick = onClick).padding(vertical = 15.dp),
        color = color, fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 1)
}

/** "Expense date": the platform calendar with the future switched off. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable private fun ExpenseDatePicker(day: String, today: String, onDismiss: () -> Unit, onPick: (String) -> Unit) {
    fun millis(value: String) = LocalDate.parse(value).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    val last = LocalDate.parse(today)
    val picker = rememberDatePickerState(initialSelectedDateMillis = millis(day), yearRange = 2000..last.year, selectableDates = object : SelectableDates {
        override fun isSelectableDate(utcTimeMillis: Long) = !Instant.ofEpochMilli(utcTimeMillis).atZone(ZoneOffset.UTC).toLocalDate().isAfter(last)
        override fun isSelectableYear(year: Int) = year <= last.year
    })
    DatePickerDialog(onDismissRequest = onDismiss, confirmButton = {
        TextButton({ picker.selectedDateMillis?.let { onPick(Instant.ofEpochMilli(it).atZone(ZoneOffset.UTC).toLocalDate().toString()) } },
            enabled = picker.selectedDateMillis != null) { Text(s("expenses.done")) }
    }, dismissButton = { TextButton(onDismiss) { Text(s("expenses.cancel")) } }) {
        DatePicker(picker, title = { Text(s("expenses.pickDate"), Modifier.padding(start = 24.dp, top = 16.dp)) })
    }
}
