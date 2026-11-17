package kz.masterapp.android.features.reports

import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*
import java.time.YearMonth
import kotlin.math.roundToInt

/**
 * The monthly report: the month on screen and what it shows. Only this screen reads the report, so there is no
 * shared store. One instance serves one session (see [reportsViewModel]), so another account's money never shows;
 * [open] starts each visit from the master's current month. [repository] is null without an `Api`.
 */
class ReportsViewModel(private val repository: ReportsRepository?, private val requests: RequestCoordinator) : ViewModel() {
    /** "loading", "loaded" or "failed". */
    var phase by mutableStateOf("loading"); private set
    /** The month on screen ("YYYY-MM"); null until the first answer names the master's current month. */
    var month by mutableStateOf<String?>(null); private set
    var page by mutableStateOf<ReportMonth?>(null); private set
    /** The master's today ("YYYY-MM-DD"): the server's once it answered. */
    var today by mutableStateOf(today().toString()); private set

    val currentMonth: String get() = today.take(7)
    val shownMonth: String get() = month ?: currentMonth
    val isCurrentMonth: Boolean get() = shownMonth == currentMonth
    /** The report covers what already happened. */
    val canGoForward: Boolean get() = shownMonth < currentMonth

    val hasExpenses: Boolean get() = (page?.expensesMinor ?: 0) > 0
    /** Any visit outcome at all: done, cancelled or missed. */
    val hasVisits: Boolean get() = page?.visits?.let { it.done + it.cancelled + it.noShow > 0 } ?: false
    val hasDoneVisits: Boolean get() = (page?.visits?.done ?: 0) > 0
    /** A Free month: only the money figures; the rest of the report is in Premium. */
    val isLocked: Boolean get() = page?.locked == true
    /** Neither visits nor expenses: there is nothing to report. A locked month always shows its lock. */
    val isEmpty: Boolean get() = phase == "loaded" && !isLocked && !hasVisits && !hasExpenses
    /** Whole percent change of income against the previous month; null when that month earned nothing. */
    val comparisonPercent: Int? get() = page?.takeIf { it.previousIncomeMinor > 0 }?.let {
        ((it.incomeMinor - it.previousIncomeMinor).toDouble() / it.previousIncomeMinor * 100).roundToInt()
    }
    /** "10" when October is the month compared against. */
    val comparedMonthNumber: String get() = YearMonth.parse(shownMonth).minusMonths(1).toString().takeLast(2)
    val trendTotalMinor: Long get() = page?.trend.orEmpty().sumOf { it.incomeMinor }
    /** The weekday with the most visits (the first of equals), null without visits. */
    val busiestWeekday: Int? get() = page?.load?.weekdays?.takeIf { days -> days.any { it > 0 } }?.let { days -> days.indexOf(days.max()) }
    val isProfitNegative: Boolean get() = hasExpenses && (page?.profitMinor ?: 0) < 0
    /** The localization key of why a month ended below zero; null otherwise. */
    val profitHintKey: String? get() = when {
        !isProfitNegative -> null
        (page?.incomeMinor ?: 0) == 0L -> "report.profitNoVisits"
        isCurrentMonth -> "report.profitCurrent"
        else -> "report.profitPast"
    }

    /** The screen opened: forget the previous visit and show the master's current month. */
    fun open(): Job? {
        month = null; page = null; phase = "loading"
        return load()
    }

    fun load(): Job? {
        val repo = repository ?: run { phase = "failed"; return null }
        if (page == null || page?.month != month) phase = "loading"
        val requested = month
        return requests.scope.launch {
            try {
                val answer = requests.read("reports") { repo.month(requested) }
                // Each month is its own read, so an older month's answer can arrive after a newer one.
                if (requested == month) { page = answer; month = answer.month; today = answer.today; phase = "loaded" }
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                if (requested == month) phase = "failed"
                if ((e as? ApiFailure)?.status == 401) requests.report(e)
            }
        }
    }

    fun shift(months: Long): Job? = select(YearMonth.parse(shownMonth).plusMonths(months).toString())

    /** Shows [target]; a future month or the one on screen does nothing. */
    fun select(target: String): Job? {
        if (target > currentMonth || target == month) return null
        month = target; page = null
        return load()
    }
}

/** Keyed by session: the page lives here rather than in a store the session resets, and must not reach the next account. */
@Composable fun reportsViewModel(dependencies: AppDependencies): ReportsViewModel =
    viewModel(key = "reports-${dependencies.session.epoch}", factory = viewModelFactory { initializer { ReportsViewModel(dependencies.reportsRepository, dependencies.session) } })
