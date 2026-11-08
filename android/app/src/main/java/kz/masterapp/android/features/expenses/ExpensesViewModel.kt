package kz.masterapp.android.features.expenses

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
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.core.*
import java.time.LocalDate
import java.time.YearMonth

/** One day of the month's list, with its total. */
data class ExpenseDay(val day: String, val totalMinor: Long, val items: List<Expense>)
/** One category's part of the month; the percents of a month add up to 100. */
data class ExpenseShare(val category: String, val totalMinor: Long, val percent: Int)

/**
 * Expenses: the month on screen, its loading state and every save with its banner. Only this screen reads
 * expenses, so there is no shared store; [open] starts each visit from the master's current month, so
 * another account's month never shows. [repository] is null without an `Api`.
 */
class ExpensesViewModel(private val repository: ExpensesRepository?, private val requests: RequestCoordinator) : ViewModel() {
    /** "loading", "loaded" or "failed". */
    var phase by mutableStateOf("loading"); private set
    /** The month on screen ("YYYY-MM"); null until the first answer names the master's current month. */
    var month by mutableStateOf<String?>(null); private set
    var page by mutableStateOf<ExpenseMonth?>(null); private set
    /** The master's today ("YYYY-MM-DD"): the server's once it answered. */
    var today by mutableStateOf(today().toString()); private set
    /** The expense just added, highlighted for a moment. */
    var highlighted by mutableStateOf<String?>(null); private set

    val busy: Boolean get() = requests.busy
    val currentMonth: String get() = today.take(7)
    val shownMonth: String get() = month ?: currentMonth
    /** There is nothing to record in a future month. */
    val canGoForward: Boolean get() = shownMonth < currentMonth
    val isEmpty: Boolean get() = phase == "loaded" && page?.items.isNullOrEmpty()

    /** The month's items by day, newest day first. */
    val days: List<ExpenseDay> get() = page?.items.orEmpty().fold(mutableListOf<ExpenseDay>()) { days, item ->
        val last = days.lastOrNull()
        if (last?.day == item.occursOn) days[days.size - 1] = last.copy(totalMinor = last.totalMinor + item.amountMinor, items = last.items + item)
        else days.add(ExpenseDay(item.occursOn, item.amountMinor, listOf(item)))
        days
    }

    val shares: List<ExpenseShare> get() {
        val categories = page?.categories.orEmpty()
        return categories.zip(percents(categories.map { it.totalMinor })) { total, percent -> ExpenseShare(total.category, total.totalMinor, percent) }
    }

    private val connected: ExpensesRepository get() = repository ?: throw ApiFailure(key = "android.serverInvalid")

    // Reads

    /** The screen opened: forget the previous visit and show [initialMonth], or the master's current month. */
    fun open(initialMonth: String? = null): Job? {
        month = initialMonth; page = null; phase = "loading"; highlighted = null
        return load()
    }

    fun load(): Job? {
        val repo = repository ?: run { phase = "failed"; return null }
        if (page == null || page?.month != month) phase = "loading"
        val requested = month
        return requests.scope.launch {
            try {
                val answer = requests.read("expenses") { repo.month(requested) }
                // Each month is its own read, so an older month's answer can arrive after a newer one.
                if (requested == month) apply(answer)
            } catch (e: CancellationException) { throw e } catch (e: Exception) {
                if (requested == month) phase = "failed"
                if ((e as? ApiFailure)?.status == 401) requests.report(e)
            }
        }
    }

    fun shift(months: Long): Job? {
        val next = YearMonth.parse(shownMonth).plusMonths(months).toString()
        if (next > currentMonth) return null
        month = next; page = null
        return load()
    }

    // Saves

    /** Creates ([id] null) or edits an expense, then shows the month it falls in. */
    fun save(id: String?, input: ExpenseInput, onDone: () -> Unit) = saving({ repo ->
        val before = page?.items.orEmpty().map { it.id }.toSet()
        repo.save(id, input)
        // Saved: the sheet closes whatever the refresh does, so Save can't create the same expense twice.
        onDone()
        if (id == null) requests.showBanner("banner.expenseAdded", listOf(money(input.amountMinor))) else requests.showBanner("banner.expenseSaved")
        if (id == null) month = input.spentOn.take(7)
        refresh(repo)?.let { answer -> if (id == null) answer.items.firstOrNull { it.id !in before }?.let { flash(it.id) } }
    })

    fun stop(id: String, onDone: () -> Unit) = saving({ repo ->
        repo.stop(id)
        onDone()
        requests.showBanner("banner.expenseStopped")
        refresh(repo)
    })

    fun delete(id: String, onDone: () -> Unit) = saving({ repo ->
        repo.delete(id)
        onDone()
        requests.showBanner("banner.expenseDeleted")
        refresh(repo)
    })

    private fun saving(action: suspend (ExpensesRepository) -> Unit) = requests.save { action(connected) }

    /**
     * Re-reads the month after a save. A failure is not the save's: the month shows the error state with its
     * retry instead, and a 401 still reaches the session. The sheet is already closed, so the master may have moved
     * to another month meanwhile: the answer, or the failure, then belongs to a month no longer on screen and is dropped.
     */
    private suspend fun refresh(repo: ExpensesRepository): ExpenseMonth? {
        val requested = month
        return try {
            repo.month(requested).takeIf { requested == month }?.also(::apply)
        } catch (e: CancellationException) { throw e } catch (e: Exception) {
            if (requested == month) { page = null; phase = "failed" }
            if ((e as? ApiFailure)?.status == 401) requests.report(e)
            null
        }
    }

    private fun apply(answer: ExpenseMonth) {
        page = answer; month = answer.month; today = answer.today; phase = "loaded"
    }

    private fun flash(id: String) {
        highlighted = id
        requests.scope.launch { delay(1_500); if (highlighted == id) highlighted = null }
    }

    companion object {
        /** Whole percents of [totals] that always add up to 100: the largest remainders get the rest. */
        fun percents(totals: List<Long>): List<Int> {
            val sum = totals.sum()
            if (sum <= 0) return totals.map { 0 }
            val exact = totals.map { it * 100.0 / sum }
            val result = exact.map { it.toInt() }.toMutableList()
            val order = exact.indices.sortedByDescending { exact[it] - result[it] }
            order.take(100 - result.sum()).forEach { result[it]++ }
            return result
        }

        /** The day a monthly expense starting on [spentOn] next occurs after [today]. */
        fun nextOccurrence(spentOn: String, today: String): String {
            val first = LocalDate.parse(spentOn)
            var month = YearMonth.parse(maxOf(spentOn, today).take(7))
            repeat(3) {
                val day = month.atDay(minOf(first.dayOfMonth, month.lengthOfMonth())).toString()
                if (day > today && day >= spentOn) return day
                month = month.plusMonths(1)
            }
            return spentOn
        }
    }
}

/** Keyed by session: the page lives here rather than in a store the session resets, and must not reach the next account. */
@Composable fun expensesViewModel(dependencies: AppDependencies): ExpensesViewModel =
    viewModel(key = "expenses-${dependencies.session.epoch}", factory = viewModelFactory { initializer { ExpensesViewModel(dependencies.expensesRepository, dependencies.session) } })
