package kz.masterapp.android.features.reports

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.rounded.KeyboardArrowRight
import androidx.compose.material.icons.rounded.Add
import androidx.compose.material.icons.rounded.BarChart
import androidx.compose.material.icons.rounded.Schedule
import androidx.compose.material.icons.rounded.WifiOff
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import android.os.Build
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.semantics.clearAndSetSemantics
import kz.masterapp.android.features.subscription.JazuFlower
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kz.masterapp.android.*
import kz.masterapp.core.*
import java.text.NumberFormat
import java.time.LocalDate
import java.time.YearMonth
import java.time.format.DateTimeFormatter
import java.time.format.TextStyle
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToInt

private val Secondary = Color(0xFF7B848D)
private val Faint = Color(0xFF9AA2AA)
private val BrandDark = Color(0xFF0B7A58)
private val Bar = Color(0xFFCFE9DE)
private val StripeOnBrand = Color(0xFF3FB78D)
private val EmptyBar = Color(0xFFEEF1F0)
private val Track = Color(0xFFF1F5F3)
private val Loss = Color(0xFFB0532F)
private val LossTint = Color(0xFFFBEAE3)
private val Returning = Color(0xFF3A7BD5)
private val Lapsed = Color(0xFFE08A2E)
private val LapsedTint = Color(0xFFFCEFE0)
private val LapsedText = Color(0xFFB86A1C)
private val AddHint = Color(0xFF3F6B5C)
private val Skeleton = Color(0xFFE5EBE8)
private val Note = Color(0xFF5B646D)
private val CardShape = RoundedCornerShape(22.dp)
private val TileShape = RoundedCornerShape(16.dp)

@Composable private fun locale() = Locale.forLanguageTag(LocalLanguage.current)

private fun signedMoney(minor: Long) = (if (minor < 0) "−" else "") + money(abs(minor))

/** "November 2026". */
@Composable private fun monthTitle(month: String): String {
    val locale = locale()
    return YearMonth.parse(month).format(DateTimeFormatter.ofPattern("LLLL yyyy", locale)).replaceFirstChar { it.titlecase(locale) }
}

/** "November". */
@Composable private fun monthName(month: String): String {
    val locale = locale()
    return YearMonth.parse(month).format(DateTimeFormatter.ofPattern("LLLL", locale)).replaceFirstChar { it.titlecase(locale) }
}

/** A bar's month: "окт". */
@Composable private fun shortMonth(month: String) = YearMonth.parse(month).format(DateTimeFormatter.ofPattern("LLL", locale())).replace(".", "")

/** A weekday's day of a week that starts on a Monday: January 1, 2024 was one. */
private fun weekdayOf(index: Int) = LocalDate.of(2024, 1, 1 + index).dayOfWeek

@Composable private fun weekdayShort(index: Int): String {
    val locale = locale()
    return weekdayOf(index).getDisplayName(TextStyle.SHORT_STANDALONE, locale).replace(".", "").replaceFirstChar { it.titlecase(locale) }
}

/** "Суббота, 16:00–19:00". */
@Composable private fun busiestLabel(slot: ReportBusiestSlot): String {
    val locale = locale()
    val name = weekdayOf(slot.weekday).getDisplayName(TextStyle.FULL_STANDALONE, locale).replaceFirstChar { it.titlecase(locale) }
    return "%s, %02d:00–%02d:00".format(Locale.ROOT, name, slot.startHour, slot.endHour)
}

/** A bar's label: "612 тыс", "1,2 млн" or "0". */
@Composable private fun compact(minor: Long): String {
    val tenge = minor / 100
    if (tenge <= 0) return "0"
    if (tenge >= 1_000_000) {
        val value = NumberFormat.getNumberInstance(locale()).apply { minimumFractionDigits = 1; maximumFractionDigits = 1 }.format(tenge / 1_000_000.0)
        return s("report.millions", value)
    }
    return s("report.thousands", (tenge / 1_000.0).roundToInt().toString())
}

/** Report (More → Report): one month's money, visits, workload, clients and top services. */
@Composable fun ReportsScreen(dependencies: AppDependencies) {
    val vm = reportsViewModel(dependencies)
    val router = dependencies.router
    BackHandler { router.reportScreen = false }
    // Back from the month's expenses keeps that month on screen and picks up what changed there.
    LaunchedEffect(Unit) { if (router.expensesMonth != null) { router.expensesMonth = null; vm.load() } else vm.open() }
    val openExpenses = { router.expensesMonth = vm.shownMonth; router.expensesScreen = true }
    // Premium bought or restored over the locked report: read the month again, now in full.
    val premium = dependencies.subscription.status?.isRunning == true
    LaunchedEffect(premium) { if (premium && vm.isLocked) vm.load() }
    Column(Modifier.fillMaxSize().background(Soft).testTag("report")) {
        PageTop(s("report.title"), { router.reportScreen = false })
        Column(Modifier.weight(1f).verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            MonthSwitcher(vm)
            val page = vm.page
            when {
                vm.phase == "loading" -> LoadingBlocks()
                vm.phase == "failed" -> Failure { vm.load() }
                vm.isEmpty -> Empty(vm)
                page != null -> {
                    if (vm.isCurrentMonth) PartialNote(page)
                    Hero(vm, page, openExpenses)
                    if (page.locked) Locked(vm, page, dependencies) else {
                        Trend(vm, page)
                        if (vm.hasVisits) Visits(page) else NoVisits()
                        if (vm.hasDoneVisits) {
                            Load(vm, page)
                            Clients(page) { router.showLapsedClients() }
                            TopServices(page)
                        }
                    }
                }
            }
        }
    }
}

/** Free sees the money figures; the rest of the report shows blurred over sample data, under an offer of Premium. */
@Composable private fun Locked(vm: ReportsViewModel, page: ReportMonth, dependencies: AppDependencies) {
    val store = dependencies.subscription
    LaunchedEffect(Unit) { if (store.plan == null) store.load() }
    val sample = sampleReport(page.month, page.today)
    Box(Modifier.fillMaxWidth()) {
        // Blur needs Android 12; below it the sample only fades further.
        Column(Modifier.fillMaxWidth().heightIn(max = 500.dp).clipToBounds().blur(7.dp)
            .alpha(if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) 0.75f else 0.3f).clearAndSetSemantics {},
            verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Trend(vm, sample)
            Visits(sample)
            Clients(sample) {}
            TopServices(sample)
        }
        Column(Modifier.padding(start = 14.dp, end = 14.dp, top = 56.dp).fillMaxWidth()
            .shadow(20.dp, RoundedCornerShape(24.dp), ambientColor = Ink.copy(alpha = 0.16f), spotColor = Ink.copy(alpha = 0.16f))
            .clip(RoundedCornerShape(24.dp)).background(Color.White).padding(start = 20.dp, end = 20.dp, top = 22.dp, bottom = 18.dp).testTag("report-locked"),
            horizontalAlignment = Alignment.CenterHorizontally) {
            Box(Modifier.size(64.dp).clip(RoundedCornerShape(22.dp)).background(Color(0xFFE7F5EF)), contentAlignment = Alignment.Center) {
                JazuFlower(44.dp, dark = false)
            }
            Text(s("report.lockedTitle"), Modifier.padding(top = 14.dp), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text(s("report.lockedText"), Modifier.padding(top = 6.dp), color = Secondary, fontSize = 13.5.sp, lineHeight = 19.sp, textAlign = TextAlign.Center)
            Text(s(if (store.offersTrial) "paywall.ctaTrial" else "paywall.ctaBuy"), Modifier.padding(top = 16.dp).fillMaxWidth().clip(CircleShape).background(Green)
                .clickable { dependencies.router.openPaywall(opensReport = true) }.padding(vertical = 15.dp).testTag("report-unlock"),
                color = Color.White, fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center)
            Text(s(if (store.offersTrial) "paywall.trialBadge" else "paywall.cancelAnytime"), Modifier.padding(top = 8.dp), color = Faint, fontSize = 12.sp)
        }
    }
}

/** A made-up busy month the locked report shows blurred. */
@Composable private fun sampleReport(month: String, today: String): ReportMonth {
    val income = listOf(410_000L, 465_000L, 498_000L, 521_000L, 540_000L, 612_000L)
    val start = YearMonth.parse(month).minusMonths(5)
    return ReportMonth(month, today, incomeMinor = 61_200_000, expensesMinor = 24_800_000, previousIncomeMinor = 54_000_000,
        trend = income.mapIndexed { index, tenge -> ReportTrendPoint(start.plusMonths(index.toLong()).toString(), tenge * 100) },
        visits = ReportVisits(78, 6, 3, 784_600, 2_400_000),
        load = ReportLoad(listOf(9, 11, 12, 13, 16, 14, 3), ReportBusiestSlot(4, 16, 19)),
        clients = ReportClients(9, 43, 14),
        topServices = listOf(
            ReportService(s("serviceCatalog.gelPolish"), "#BE185D", 41, 28_700_000),
            ReportService(s("registrationMocks.servicePedicure"), "#2563EB", 18, 16_200_000),
            ReportService(s("serviceCatalog.nailExtensions"), "#7C3AED", 9, 10_800_000),
            ReportService(s("serviceCatalog.nailDesign"), "#B45309", 10, 7_100_000),
        ))
}

@Composable private fun Card(content: @Composable ColumnScope.() -> Unit) {
    Column(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(horizontal = 18.dp, vertical = 16.dp), content = content)
}

@Composable private fun CardTitle(title: String, trailing: String? = null) {
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title, Modifier.weight(1f), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold)
        if (trailing != null) Text(trailing, color = Faint, fontSize = 12.sp, maxLines = 1)
    }
}

@Composable private fun Tile(modifier: Modifier = Modifier, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.clip(TileShape).background(Soft).padding(horizontal = 13.dp, vertical = 11.dp), content = content)
}

@Composable private fun MonthSwitcher(vm: ReportsViewModel) {
    Row(Modifier.fillMaxWidth().clip(CardShape).background(Color.White).padding(6.dp), verticalAlignment = Alignment.CenterVertically) {
        IconButton({ vm.shift(-1) }, Modifier.size(36.dp).clip(CircleShape).background(Soft).testTag("report-previous")) {
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowLeft, s("expenses.previousMonth"), tint = Ink)
        }
        Text(monthTitle(vm.shownMonth), Modifier.weight(1f), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        IconButton({ vm.shift(1) }, Modifier.size(36.dp).clip(CircleShape).background(if (vm.canGoForward) Soft else Color.Transparent).testTag("report-next"), enabled = vm.canGoForward) {
            Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, s("expenses.nextMonth"), tint = if (vm.canGoForward) Ink else Chevron)
        }
    }
}

@Composable private fun PartialNote(page: ReportMonth) {
    val day = LocalDate.parse(page.today).format(DateTimeFormatter.ofPattern("d MMMM", locale()))
    Row(Modifier.fillMaxWidth().clip(TileShape).background(Color.White).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Rounded.Schedule, null, Modifier.size(18.dp), tint = Green)
        Text(s("report.partial", monthName(page.month), day), color = Note, fontSize = 13.sp, fontWeight = FontWeight.Medium)
    }
}

@Composable private fun ComparisonBadge(vm: ReportsViewModel, fontSize: TextUnit, horizontal: Dp, vertical: Dp, modifier: Modifier = Modifier) {
    val percent = vm.comparisonPercent ?: return
    val arrow = if (percent > 0) "▲ " else if (percent < 0) "▼ " else ""
    val growing = percent >= 0
    Text("$arrow${abs(percent)}% ${s("report.vs.${vm.comparedMonthNumber}")}", modifier.clip(CircleShape).background(if (growing) Mint else LossTint)
        .padding(horizontal = horizontal, vertical = vertical), color = if (growing) BrandDark else Loss, fontSize = fontSize, fontWeight = FontWeight.SemiBold, maxLines = 1)
}

@Composable private fun Hero(vm: ReportsViewModel, page: ReportMonth, openExpenses: () -> Unit) {
    Card {
        Text(s(if (vm.hasExpenses) "report.heroProfit" else "report.heroIncome").uppercase(locale()), color = Faint, fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 1.sp)
        Row(Modifier.fillMaxWidth().padding(top = 6.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(if (vm.hasExpenses) signedMoney(page.profitMinor) else money(page.incomeMinor), Modifier.weight(1f),
                color = if (vm.isProfitNegative) Loss else Ink, fontSize = 34.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            if (!vm.hasExpenses) ComparisonBadge(vm, 12.sp, 10.dp, 4.dp)
        }
        vm.profitHintKey?.let { Text(s(it), Modifier.padding(top = 4.dp), color = Loss, fontSize = 12.5.sp) }
        if (vm.hasExpenses) MoneyTiles(vm, page, openExpenses) else AddExpenses(openExpenses)
        Text(s("report.footnote"), Modifier.padding(top = 12.dp), color = Faint, fontSize = 11.5.sp)
    }
}

@Composable private fun MoneyTiles(vm: ReportsViewModel, page: ReportMonth, openExpenses: () -> Unit) {
    Row(Modifier.fillMaxWidth().padding(top = 14.dp).height(IntrinsicSize.Min), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Tile(Modifier.weight(1f).fillMaxHeight()) {
            Text(s("report.income"), color = Secondary, fontSize = 12.sp)
            Text(money(page.incomeMinor), Modifier.padding(top = 3.dp), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            ComparisonBadge(vm, 11.sp, 8.dp, 3.dp, Modifier.padding(top = 6.dp))
        }
        Tile(Modifier.weight(1f).fillMaxHeight().clip(TileShape).clickable(onClick = openExpenses).testTag("report-open-expenses")) {
            Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                Text(s("report.expenses"), Modifier.weight(1f), color = Secondary, fontSize = 12.sp)
                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, Modifier.size(16.dp), tint = Chevron)
            }
            Text(money(page.expensesMinor), Modifier.padding(top = 3.dp), color = Ink, fontSize = 16.sp, fontWeight = FontWeight.Bold, maxLines = 1)
            Text(s("report.openExpenses"), Modifier.padding(top = 6.dp), color = BrandDark, fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

@Composable private fun AddExpenses(openExpenses: () -> Unit) {
    Row(Modifier.padding(top = 14.dp).fillMaxWidth().clip(TileShape).background(Mint).clickable(onClick = openExpenses).padding(horizontal = 14.dp, vertical = 12.dp).testTag("report-add-expenses"),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Box(Modifier.size(32.dp).clip(RoundedCornerShape(11.dp)).background(Color.White), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Add, null, tint = Green) }
        Column(Modifier.weight(1f)) {
            Text(s("report.addExpenses"), color = BrandDark, fontSize = 14.sp, fontWeight = FontWeight.SemiBold)
            Text(s("report.addExpensesHint"), Modifier.padding(top = 1.dp), color = AddHint, fontSize = 12.5.sp)
        }
        Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = BrandDark)
    }
}

@Composable private fun Trend(vm: ReportsViewModel, page: ReportMonth) {
    val top = max(1L, page.trend.maxOfOrNull { it.incomeMinor } ?: 1L)
    Card {
        CardTitle(s("report.chartTitle"), s("report.chartSum", money(vm.trendTotalMinor)))
        Row(Modifier.fillMaxWidth().padding(top = 12.dp).height(136.dp), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.Bottom) {
            page.trend.forEach { point ->
                val selected = point.month == vm.shownMonth
                val weight = if (selected) FontWeight.Bold else FontWeight.Medium
                val tone = if (selected) Ink else Faint
                val height = if (point.incomeMinor > 0) max(4f, point.incomeMinor.toFloat() / top * 96f).dp else 2.dp
                Column(Modifier.weight(1f).clickable { vm.select(point.month) }.testTag("report-bar-${point.month}"),
                    horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.Bottom)) {
                    Text(compact(point.incomeMinor), color = tone, fontSize = 10.5.sp, fontWeight = weight, maxLines = 1, overflow = TextOverflow.Clip)
                    StripedBar(selected, point.month == vm.currentMonth, Modifier.widthIn(max = 38.dp).fillMaxWidth().height(height).clip(RoundedCornerShape(8.dp)))
                    Text(shortMonth(point.month), color = tone, fontSize = 11.5.sp, fontWeight = weight, maxLines = 1)
                }
            }
        }
    }
}

/** A chart bar; diagonal stripes mark a month that isn't over. */
@Composable private fun StripedBar(selected: Boolean, striped: Boolean, modifier: Modifier) {
    val color = if (selected) Green else Bar
    val stripe = if (selected) StripeOnBrand else Mint
    Canvas(modifier) {
        drawRect(color)
        if (!striped) return@Canvas
        var x = -size.height
        while (x < size.width) {
            drawLine(stripe, Offset(x, size.height), Offset(x + size.height, 0f), strokeWidth = 3.dp.toPx())
            x += 10.dp.toPx()
        }
    }
}

@Composable private fun NoVisits() {
    Card {
        Text(s("report.noVisitsTitle"), Modifier.fillMaxWidth().padding(top = 6.dp), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(s("report.noVisitsHint"), Modifier.fillMaxWidth().padding(top = 4.dp, bottom = 6.dp), color = Secondary, fontSize = 13.sp, textAlign = TextAlign.Center)
    }
}

@Composable private fun Stat(title: String, value: String, modifier: Modifier, color: Color = Ink) {
    Tile(modifier) {
        Text(title, color = Secondary, fontSize = 12.sp, maxLines = 1)
        Text(value, Modifier.padding(top = 2.dp), color = color, fontSize = 20.sp, fontWeight = FontWeight.Bold, maxLines = 1)
    }
}

@Composable private fun Visits(page: ReportMonth) {
    val visits = page.visits
    Card {
        CardTitle(s("report.visits"))
        Column(Modifier.padding(top = 12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Stat(s("report.done"), "${visits.done}", Modifier.weight(1f))
                Stat(s("report.average"), if (visits.done > 0) money(visits.averageMinor) else "—", Modifier.weight(1f))
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Stat(s("report.cancelled"), "${visits.cancelled}", Modifier.weight(1f))
                Stat(s("report.noShow"), "${visits.noShow}", Modifier.weight(1f), if (visits.noShow > 0) Loss else Ink)
            }
        }
        if (visits.noShowLossMinor > 0) Row(Modifier.padding(top = 10.dp).fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(LossTint).padding(horizontal = 13.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Text(s("report.loss"), Modifier.weight(1f), color = Loss, fontSize = 13.sp, fontWeight = FontWeight.Medium)
            Text(money(visits.noShowLossMinor), color = Loss, fontSize = 14.sp, fontWeight = FontWeight.Bold)
        }
    }
}

@Composable private fun Load(vm: ReportsViewModel, page: ReportMonth) {
    val top = max(1, page.load.weekdays.maxOrNull() ?: 1)
    Card {
        CardTitle(s("report.load"))
        Text(s("report.loadHint"), Modifier.padding(top = 2.dp), color = Faint, fontSize = 12.5.sp)
        Row(Modifier.fillMaxWidth().padding(top = 12.dp).height(110.dp), horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.Bottom) {
            page.load.weekdays.forEachIndexed { index, count ->
                val isTop = index == vm.busiestWeekday
                val weight = if (isTop) FontWeight.Bold else FontWeight.Medium
                val tone = if (isTop) Ink else Faint
                Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(5.dp, Alignment.Bottom)) {
                    Text(if (count > 0) "$count" else "", color = tone, fontSize = 11.sp, fontWeight = weight)
                    Box(Modifier.widthIn(max = 30.dp).fillMaxWidth().height(max(3f, count.toFloat() / top * 72f).dp).clip(RoundedCornerShape(7.dp))
                        .background(if (count == 0) EmptyBar else if (isTop) Green else Bar))
                    Text(weekdayShort(index), color = tone, fontSize = 11.5.sp, fontWeight = weight, maxLines = 1)
                }
            }
        }
        page.load.busiest?.let { slot ->
            Row(Modifier.padding(top = 14.dp).fillMaxWidth().clip(TileShape).background(Soft).padding(horizontal = 13.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                Box(Modifier.size(34.dp).clip(RoundedCornerShape(11.dp)).background(Color.White), contentAlignment = Alignment.Center) { Icon(Icons.Rounded.Schedule, null, Modifier.size(18.dp), tint = Green) }
                Column {
                    Text(s("report.busiest"), color = Secondary, fontSize = 12.sp)
                    Text(busiestLabel(slot), Modifier.padding(top = 1.dp), color = Ink, fontSize = 15.sp, fontWeight = FontWeight.Bold)
                }
            }
        }
    }
}

@Composable private fun ClientStat(title: String, value: Int, dot: Color, modifier: Modifier) {
    Tile(modifier) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Box(Modifier.size(8.dp).clip(CircleShape).background(dot))
            Text(title, color = Secondary, fontSize = 12.sp, maxLines = 1)
        }
        Text("$value", Modifier.padding(top = 2.dp), color = Ink, fontSize = 20.sp, fontWeight = FontWeight.Bold)
    }
}

@Composable private fun Clients(page: ReportMonth, openLapsed: () -> Unit) {
    val clients = page.clients
    val total = clients.new + clients.returning
    Card {
        CardTitle(s("report.clients"), s("report.clientsMonth", plural("plural.client", total)))
        Row(Modifier.padding(top = 12.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            ClientStat(s("report.clientsNew"), clients.new, Green, Modifier.weight(1f))
            ClientStat(s("report.clientsReturning"), clients.returning, Returning, Modifier.weight(1f))
        }
        Row(Modifier.padding(top = 10.dp).fillMaxWidth().height(8.dp).clip(RoundedCornerShape(4.dp)), horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            if (clients.new > 0) Box(Modifier.weight(clients.new.toFloat()).fillMaxHeight().background(Green))
            if (clients.returning > 0) Box(Modifier.weight(clients.returning.toFloat()).fillMaxHeight().background(Returning))
        }
        clients.lapsed?.let { count ->
            Box(Modifier.padding(top = 12.dp).fillMaxWidth().height(1.dp).background(Track))
            Row(Modifier.fillMaxWidth().clickable(onClick = openLapsed).padding(top = 12.dp, bottom = 2.dp).testTag("report-lapsed"),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                Box(Modifier.size(10.dp).clip(CircleShape).background(Lapsed))
                Column(Modifier.weight(1f)) {
                    Text(s("report.lapsed"), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium)
                    Text(s("report.lapsedHint"), Modifier.padding(top = 1.dp), color = Faint, fontSize = 12.sp)
                }
                Text("$count", Modifier.clip(CircleShape).background(LapsedTint).padding(horizontal = 10.dp, vertical = 3.dp), color = LapsedText, fontSize = 13.sp, fontWeight = FontWeight.Bold)
                Icon(Icons.AutoMirrored.Rounded.KeyboardArrowRight, null, tint = Chevron)
            }
        }
    }
}

private fun serviceColor(hex: String?) = Color(android.graphics.Color.parseColor(hex ?: "#0F9E72"))

@Composable private fun TopServices(page: ReportMonth) {
    val top = max(1L, page.topServices.firstOrNull()?.totalMinor ?: 1L)
    Card {
        CardTitle(s("report.top"), s("report.beforeDiscounts"))
        Column(Modifier.padding(top = 8.dp)) {
            page.topServices.forEach { service ->
                val color = serviceColor(service.color)
                Column(Modifier.padding(vertical = 9.dp), verticalArrangement = Arrangement.spacedBy(7.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        Box(Modifier.size(8.dp, 22.dp).clip(RoundedCornerShape(4.dp)).background(color))
                        Text(service.name, Modifier.weight(1f), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Medium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text("× ${service.count}", color = Faint, fontSize = 12.5.sp)
                        Text(money(service.totalMinor), Modifier.widthIn(min = 92.dp), color = Ink, fontSize = 14.5.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, maxLines = 1)
                    }
                    Box(Modifier.padding(start = 18.dp).fillMaxWidth().height(5.dp).clip(CircleShape).background(Track)) {
                        Box(Modifier.fillMaxWidth(service.totalMinor.toFloat() / top).fillMaxHeight().clip(CircleShape).background(color.copy(alpha = 0.55f)))
                    }
                }
            }
        }
    }
}

@Composable private fun StateIcon(fill: Color, content: @Composable () -> Unit) {
    Box(Modifier.padding(bottom = 10.dp).size(64.dp).clip(RoundedCornerShape(22.dp)).background(fill), contentAlignment = Alignment.Center) { content() }
}

@Composable private fun Empty(vm: ReportsViewModel) {
    val shape: Shape = RoundedCornerShape(24.dp)
    val dash = PathEffect.dashPathEffect(floatArrayOf(14f, 10f))
    Box(Modifier.padding(top = 4.dp).fillMaxWidth()) {
        Canvas(Modifier.matchParentSize()) {
            drawRoundRect(Chevron, cornerRadius = androidx.compose.ui.geometry.CornerRadius(24.dp.toPx()), style = Stroke(1.5.dp.toPx(), pathEffect = dash))
        }
        Column(Modifier.fillMaxWidth().clip(shape).padding(horizontal = 24.dp, vertical = 30.dp).testTag("report-empty"),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
            StateIcon(Mint) { Icon(Icons.Rounded.BarChart, null, tint = Green) }
            Text(s("report.emptyTitle"), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
            Text(s(if (vm.isCurrentMonth) "report.emptyCurrent" else "report.emptyPast"), color = Secondary, fontSize = 13.5.sp, textAlign = TextAlign.Center)
        }
    }
}

@Composable private fun Failure(retry: () -> Unit) {
    Column(Modifier.padding(top = 4.dp).fillMaxWidth().clip(RoundedCornerShape(24.dp)).background(Color.White).padding(start = 24.dp, end = 24.dp, top = 32.dp, bottom = 22.dp).testTag("report-error"),
        horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(6.dp)) {
        StateIcon(LossTint) { Icon(Icons.Rounded.WifiOff, null, tint = Loss) }
        Text(s("report.errorTitle"), color = Ink, fontSize = 18.sp, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center)
        Text(s("expenses.errorHint"), color = Secondary, fontSize = 13.5.sp, textAlign = TextAlign.Center)
        OutlinedButton(retry, Modifier.padding(top = 14.dp).fillMaxWidth()) { Text(s("expenses.retry"), color = BrandDark, fontWeight = FontWeight.SemiBold) }
    }
}

@Composable private fun LoadingBlocks() {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp), modifier = Modifier.testTag("report-loading")) {
        Card {
            Box(Modifier.size(130.dp, 10.dp).clip(RoundedCornerShape(6.dp)).background(Skeleton))
            Box(Modifier.padding(top = 12.dp).size(210.dp, 32.dp).clip(RoundedCornerShape(8.dp)).background(Skeleton))
            Row(Modifier.padding(top = 18.dp), horizontalArrangement = Arrangement.spacedBy(10.dp)) { repeat(2) { Box(Modifier.weight(1f).height(52.dp).clip(TileShape).background(EmptyBar)) } }
        }
        Card {
            Row(Modifier.fillMaxWidth().height(114.dp), horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.Bottom) {
                listOf(0.4f, 0.55f, 0.48f, 0.7f, 0.82f, 0.3f).forEach { share -> Box(Modifier.weight(1f).fillMaxHeight(share).clip(RoundedCornerShape(8.dp)).background(Skeleton)) }
            }
        }
        Card {
            repeat(2) { row ->
                Row(Modifier.padding(top = if (row == 0) 0.dp else 8.dp), horizontalArrangement = Arrangement.spacedBy(8.dp)) { repeat(2) { Box(Modifier.weight(1f).height(62.dp).clip(TileShape).background(EmptyBar)) } }
            }
        }
    }
}
