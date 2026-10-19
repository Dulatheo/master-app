@file:OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
package kz.masterapp.android

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.flow.distinctUntilChanged
import kz.masterapp.core.*
import java.time.*
import java.time.format.DateTimeFormatter
import java.time.temporal.ChronoUnit
import java.util.Locale

private val weekdayKeys = listOf("mon", "tue", "wed", "thu", "fri", "sat", "sun")
fun weekStart(day: LocalDate): LocalDate = day.minusDays(day.dayOfWeek.value - 1L)
@Composable fun WeekPager(day: String, onDay: (String) -> Unit, allowPast: Boolean = true, cardStyle: Boolean = false) {
    val anchor = remember { weekStart(today()) }
    val center = if (allowPast) 2600 else 0
    fun pageFor(value: String) = (center + ChronoUnit.WEEKS.between(anchor, weekStart(LocalDate.parse(value))).toInt()).coerceIn(0, 5200)
    val pager = rememberPagerState(initialPage = pageFor(day)) { 5201 }
    val currentDay by rememberUpdatedState(day)
    val select by rememberUpdatedState(onDay)
    LaunchedEffect(day) { val page = pageFor(day); if (!pager.isScrollInProgress && pager.currentPage != page) pager.scrollToPage(page) }
    LaunchedEffect(pager) {
        var moved = false
        snapshotFlow { pager.isScrollInProgress }.distinctUntilChanged().collect { scrolling ->
            if (scrolling) moved = true
            else if (moved) {
                val selected = LocalDate.parse(currentDay)
                var next = anchor.plusWeeks((pager.settledPage - center).toLong()).plusDays(selected.dayOfWeek.value - 1L)
                if (!allowPast && next < today()) next = today()
                if (next.toString() != currentDay) select(next.toString())
                moved = false
            }
        }
    }
    HorizontalPager(pager, Modifier.fillMaxWidth().testTag("week-pager"), beyondViewportPageCount = 1) { page ->
        val monday = anchor.plusWeeks((page - center).toLong())
        Row(Modifier.fillMaxWidth().padding(horizontal = if (cardStyle) 0.dp else 12.dp), horizontalArrangement = Arrangement.spacedBy(if (cardStyle) 6.dp else 0.dp)) {
            repeat(7) { index ->
                val date = monday.plusDays(index.toLong()); val chosen = date.toString() == day
                val enabled = allowPast || date >= today()
                Column(Modifier.weight(1f).testTag("week-$date").background(if (cardStyle) { if (chosen) Green else Color.White.copy(alpha = .6f) } else Color.Transparent, RoundedCornerShape(18.dp))
                    .clickable(enabled) { onDay(date.toString()) }.padding(vertical = 8.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(s("weekday.${weekdayKeys[index]}"), color = if (chosen && cardStyle) Color.White else if (chosen) Green else Muted, fontSize = 11.sp)
                    Box(Modifier.size(36.dp).background(if (chosen && !cardStyle) Green else Color.Transparent, CircleShape), contentAlignment = Alignment.Center) {
                        Text(date.dayOfMonth.toString(), fontWeight = FontWeight.SemiBold, fontSize = 17.sp, color = if (chosen) Color.White else if (enabled) Ink else Muted.copy(alpha = .5f))
                    }
                }
            }
        }
    }
}
@Composable fun MonthsCalendar(day: String, events: List<Event>, onDay: (String) -> Unit, modifier: Modifier = Modifier, compact: Boolean = false, allowPast: Boolean = true, marked: Set<java.time.LocalDate>? = null) {
    val base = remember { YearMonth.of(today().year - 50, 1) }
    val selectedMonth = YearMonth.from(LocalDate.parse(day))
    val initialIndex = ChronoUnit.MONTHS.between(base, selectedMonth).toInt().coerceIn(0, 1199)
    val scroll = rememberLazyListState(initialFirstVisibleItemIndex = initialIndex)
    val eventDays = remember(events, marked) { marked ?: events.filter { it.active }.map { dayOf(it.start) }.toSet() }
    val language = LocalLanguage.current
    Column(modifier) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 20.dp, vertical = 8.dp)) {
            weekdayKeys.forEach { Text(s("weekday.$it"), Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center, color = Muted, fontSize = 12.sp) }
        }
        LazyColumn(Modifier.weight(1f).testTag("months-calendar"), state = scroll, contentPadding = PaddingValues(start = 20.dp, end = 20.dp, bottom = 64.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
            items(1200, key = { it }) { offset ->
                val month = base.plusMonths(offset.toLong())
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Text(month.atDay(1).format(DateTimeFormatter.ofPattern("LLLL yyyy", Locale.forLanguageTag(language))), fontSize = if (compact) 21.sp else 28.sp, fontWeight = FontWeight.Bold)
                    Surface(shape = RoundedCornerShape(24.dp), color = Color.White) {
                        Column {
                            val lead = month.atDay(1).dayOfWeek.value - 1
                            repeat((lead + month.lengthOfMonth() + 6) / 7) { week ->
                                if (week > 0) HorizontalDivider(color = Soft)
                                Row {
                                    repeat(7) { column ->
                                        val number = week * 7 + column - lead + 1
                                        val date = if (number in 1..month.lengthOfMonth()) month.atDay(number) else null
                                        val selected = date?.toString() == day
                                        val enabled = date != null && (allowPast || date >= today())
                                        Column(Modifier.weight(1f).height(if (compact) 52.dp else 72.dp)
                                            .then(if (date != null) Modifier.testTag("month-$date") else Modifier)
                                            .clickable(enabled) { onDay(date.toString()) }, horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                                            if (date != null) {
                                                Box(Modifier.size(if (compact) 32.dp else 38.dp).background(if (selected) Green else Color.Transparent, CircleShape), contentAlignment = Alignment.Center) {
                                                    Text(number.toString(), fontSize = if (compact) 15.sp else 17.sp, fontWeight = if (selected) FontWeight.Bold else FontWeight.Medium,
                                                        color = if (selected) Color.White else if (!enabled || column > 4) Muted else Ink)
                                                }
                                                Box(Modifier.size(4.dp).background(if (date in eventDays) Green else Color.Transparent, CircleShape))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
