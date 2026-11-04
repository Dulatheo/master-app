package kz.masterapp.android.features.expenses

import kz.masterapp.android.support.FakeExpensesRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** The ViewModel over fakes: the month's days and shares, month paging, which call each save makes and which banner follows. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ExpensesViewModelTest {
    private val repository = FakeExpensesRepository()
    private val requests = FakeRequestCoordinator()
    private val vm = ExpensesViewModel(repository, requests)
    private fun expense(id: String, amount: Long, category: String, day: String, monthly: Boolean = false, stoppedOn: String? = null) =
        Expense(id, amount * 100, category, "", day, monthly, stoppedOn, day)

    @Test fun percentsAlwaysAddUpTo100() {
        assertEquals(listOf(46, 23, 12, 9, 9, 1), ExpensesViewModel.percents(listOf<Long>(120_000, 60_000, 32_000, 25_000, 22_700, 2_400)))
        assertEquals(100, ExpensesViewModel.percents(listOf<Long>(1, 1, 1)).sum())
        assertEquals(listOf(0), ExpensesViewModel.percents(listOf<Long>(0)))
    }

    @Test fun aNoteIsCutAt200Utf16UnitsWithoutSplittingAnEmoji() {
        assertEquals(200, limitNote("💅".repeat(101)).length)
        assertEquals(199, limitNote("a" + "💅".repeat(100)).length)
        assertEquals("Гель-лак", limitNote("Гель-лак"))
    }

    @Test fun nextOccurrenceFollowsTheMonthsLength() {
        assertEquals("2026-02-28", ExpensesViewModel.nextOccurrence("2026-01-31", "2026-02-10"))
        assertEquals("2026-12-01", ExpensesViewModel.nextOccurrence("2026-11-01", "2026-11-04"))
        assertEquals("2026-11-10", ExpensesViewModel.nextOccurrence("2026-11-10", "2026-11-04"))
    }

    @Test fun openShowsTheCurrentMonthByDayWithItsShares() {
        repository.months["2026-11"] = listOf(expense("taxi", 2_400, "transport", "2026-11-04"), expense("gloves", 4_200, "materials", "2026-11-04"),
            expense("gel", 18_500, "materials", "2026-11-03"), expense("rent", 120_000, "rent", "2026-11-01", monthly = true))
        vm.open()
        assertEquals("loaded", vm.phase)
        assertEquals("2026-11", vm.month)
        assertEquals(listOf("2026-11-04", "2026-11-03", "2026-11-01"), vm.days.map { it.day })
        assertEquals(660_000L, vm.days[0].totalMinor)
        assertEquals(listOf("rent", "materials", "transport"), vm.shares.map { it.category })
        assertEquals(100, vm.shares.sumOf { it.percent })
        assertFalse(vm.canGoForward)
        assertNull(vm.shift(1))
        assertEquals(listOf("month:2026-11"), repository.calls)
    }

    @Test fun pagingReadsTheEarlierMonthAndAFailureShowsTheErrorState() {
        vm.open()
        vm.shift(-1)
        assertEquals("2026-10", vm.month)
        assertTrue(vm.isEmpty)
        assertTrue(vm.canGoForward)
        repository.fails = ApiFailure(status = 500)
        vm.shift(-1)
        assertEquals("failed", vm.phase)
        assertTrue(requests.reported.isEmpty())
        repository.fails = ApiFailure(status = 401)
        vm.load()
        assertEquals(1, requests.reported.size) // A 401 still reaches the session, which signs out.
    }

    @Test fun aNewExpenseShowsItsMonthAndTheAddedBanner() {
        vm.open()
        repository.months["2026-10"] = listOf(expense("new", 18_500, "materials", "2026-10-20"))
        var closed = false
        vm.save(null, ExpenseInput(1_850_000, "materials", "2026-10-20", "", "none")) { closed = true }
        assertTrue(closed)
        assertEquals(listOf("month:2026-11", "save:new", "month:2026-10"), repository.calls)
        assertEquals("2026-10", vm.month)
        assertEquals("new", vm.highlighted)
        assertEquals(listOf("banner.expenseAdded"), requests.banners)
        assertEquals(listOf(listOf<Any>(money(1_850_000))), requests.bannerArgs)
    }

    @Test fun editStopAndDeleteReloadTheMonthWithTheirBanners() {
        repository.months["2026-11"] = listOf(expense("rent", 120_000, "rent", "2026-11-01", monthly = true))
        vm.open()
        repository.calls.clear()
        vm.save("rent", ExpenseInput(13_000_000, "rent", "2026-11-01", "", "monthly")) {}
        vm.stop("rent") {}
        vm.delete("rent") {}
        assertEquals(listOf("save:rent", "month:2026-11", "stop:rent", "month:2026-11", "delete:rent", "month:2026-11"), repository.calls)
        assertEquals(listOf("banner.expenseSaved", "banner.expenseStopped", "banner.expenseDeleted"), requests.banners)
        assertNull(vm.highlighted)
    }

    @Test fun aSaveWhoseRefreshFailsStillClosesTheSheet() {
        vm.open()
        repository.readFails = ApiFailure(status = 500)
        var closed = false
        vm.save(null, ExpenseInput(100, "other", "2026-11-04", "", "none")) { closed = true }
        assertTrue(closed) // Pressing Save again would add a second expense.
        assertEquals(listOf("month:2026-11", "save:new", "month:2026-11"), repository.calls)
        assertEquals(listOf("banner.expenseAdded"), requests.banners)
        assertEquals("failed", vm.phase)
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun movingToAnotherMonthDuringTheRefreshAfterASaveKeepsThatMonth() {
        repository.months["2026-10"] = listOf(expense("old", 5_000, "other", "2026-10-15"))
        vm.open()
        // The sheet is closed while the refresh runs; the master goes back a month.
        repository.duringRead = { vm.shift(-1) }
        vm.save(null, ExpenseInput(100, "other", "2026-11-04", "", "none")) {}
        assertEquals("2026-10", vm.month)
        assertEquals(listOf("old"), vm.page?.items?.map { it.id })
        assertEquals("loaded", vm.phase)
    }

    @Test fun aFailedSaveKeepsTheSheetOpen() {
        vm.open()
        repository.fails = ApiFailure(status = 500)
        var closed = false
        vm.save(null, ExpenseInput(100, "other", "2026-11-04", "", "none")) { closed = true }
        assertFalse(closed)
        assertEquals(1, requests.reported.size)
        assertTrue(requests.banners.isEmpty())
    }
}
