package kz.masterapp.android.features.reports

import kz.masterapp.android.support.FakeReportsRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The ViewModel over a fake: which state a month is in, the income comparison, why a loss is shown, paging and a failed read. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ReportsViewModelTest {
    private val repository = FakeReportsRepository()
    private val vm = ReportsViewModel(repository, FakeRequestCoordinator())

    private fun page(month: String, income: Long = 0, expenses: Long = 0, previous: Long = 0, done: Int = 0, cancelled: Int = 0) = repository.empty(month).copy(
        incomeMinor = income * 100, expensesMinor = expenses * 100, profitMinor = (income - expenses) * 100, previousIncomeMinor = previous * 100,
        visits = ReportVisits(done, cancelled, 0, 0, 0))

    @Test fun anEmptyCurrentMonthCannotGoForward() {
        vm.open()
        assertEquals("loaded", vm.phase)
        assertEquals("2026-11", vm.month)
        assertTrue(vm.isEmpty && vm.isCurrentMonth)
        assertFalse(vm.canGoForward)
        assertNull(vm.shift(1))
        assertNull(vm.select("2026-12"))
        assertEquals("2026-11", vm.month)
    }

    @Test fun withoutExpensesIncomeLeadsAndIsCompared() {
        repository.pages["2026-11"] = page("2026-11", income = 113_000, previous = 100_000, done = 3)
        vm.open()
        assertFalse(vm.isEmpty || vm.hasExpenses)
        assertNull(vm.profitHintKey)
        assertEquals(13, vm.comparisonPercent)
        assertEquals("10", vm.comparedMonthNumber)
    }

    @Test fun aLossSaysWhy() {
        repository.pages["2026-11"] = page("2026-11", income = 10_000, expenses = 20_000, done = 1)
        repository.pages["2026-10"] = page("2026-10", income = 50_000, expenses = 80_000, previous = 100_000, done = 2)
        repository.pages["2026-09"] = page("2026-09", expenses = 30_000)
        vm.open()
        assertEquals("report.profitCurrent", vm.profitHintKey)
        vm.shift(-1)
        assertEquals("2026-10", vm.month)
        assertTrue(vm.canGoForward && vm.isProfitNegative)
        assertEquals("report.profitPast", vm.profitHintKey)
        assertEquals(-50, vm.comparisonPercent)
        vm.select("2026-09")
        assertEquals("report.profitNoVisits", vm.profitHintKey)
        assertNull(vm.comparisonPercent)
        assertTrue(vm.hasExpenses && !vm.hasVisits && !vm.isEmpty)
    }

    @Test fun cancellationsAloneStillShowTheVisits() {
        repository.pages["2026-11"] = page("2026-11", cancelled = 2)
        vm.open()
        assertTrue(vm.hasVisits && !vm.hasDoneVisits && !vm.isEmpty)
    }

    @Test fun chartAndWorkloadSummaries() {
        val july = page("2026-07", done = 5)
        repository.pages["2026-07"] = july.copy(load = ReportLoad(listOf(1, 0, 2, 0, 2, 0, 0), null),
            trend = july.trend.mapIndexed { index, point -> point.copy(incomeMinor = if (index == 0) 200 else if (index == 5) 100 else 0) })
        vm.open()
        assertNull(vm.busiestWeekday)
        vm.select("2026-07")
        assertEquals(2, vm.busiestWeekday)
        assertEquals(300L, vm.trendTotalMinor)
    }

    @Test fun aFailedReadRecovers() {
        repository.fails = ApiFailure(key = "android.serverInvalid")
        vm.open()
        assertEquals("failed", vm.phase)
        repository.fails = null
        vm.load()
        assertEquals("loaded", vm.phase)
    }

    @Test fun reopeningForgetsThePreviousMonth() {
        vm.open()
        vm.shift(-2)
        assertEquals("2026-09", vm.month)
        vm.open()
        assertEquals("2026-11", vm.month)
        assertEquals(listOf("2026-11", "2026-09", "2026-11"), repository.calls)
    }

    @Test fun theReportDecodesTheServersAnswer() {
        val answer = """{"month":"2026-11","today":"2026-11-04","incomeMinor":100,"expensesMinor":0,"profitMinor":100,"previousIncomeMinor":0,
            "trend":[{"month":"2026-11","incomeMinor":100}],"visits":{"done":1,"cancelled":0,"noShow":0,"averageMinor":100,"noShowLossMinor":0},
            "load":{"weekdays":[1,0,0,0,0,0,0],"busiest":{"weekday":0,"startHour":22,"endHour":1}},
            "clients":{"new":1,"returning":0,"lapsed":null},"topServices":[{"name":"Маникюр","color":null,"count":1,"totalMinor":100}]}"""
        val page = wireJson.decodeFromString(ReportMonth.serializer(), answer)
        assertEquals(1, page.load.busiest?.endHour)
        assertNull(page.clients.lapsed)
        assertNull(page.topServices[0].color)
    }
}
