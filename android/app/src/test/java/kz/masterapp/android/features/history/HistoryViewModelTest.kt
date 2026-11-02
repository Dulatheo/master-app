package kz.masterapp.android.features.history

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.android.support.FakeHistoryRepository
import kz.masterapp.android.support.FakeHistoryRepository.Call
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: what is requested, paging, grouping and the generation
 * drop. Stale-error dropping, 401 handling and the retry belong to the real coordinator and are
 * pinned in `HistoryBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class HistoryViewModelTest {
    private val repository = FakeHistoryRepository()
    private val requests = FakeRequestCoordinator()
    private val merged = mutableListOf<HistoryPage>()
    private var canMerge = true
    private lateinit var store: HistoryStore
    private lateinit var vm: HistoryViewModel
    private fun visit(id: String, day: Int = 20, hour: Int = 10) =
        Event(id, "booking", start = "2026-10-%02dT%02d:00:00Z".format(day, hour), end = "2026-10-%02dT%02d:30:00Z".format(day, hour), status = "scheduled")
    private fun visits(count: Int, prefix: String = "v") = (0 until count).map { visit("$prefix$it") }

    @Before fun setup() {
        store = HistoryStore(requests, repository) { page -> merged.add(page); canMerge }
        vm = HistoryViewModel(store, requests)
    }

    @Test fun periodAndFilterArePassedThroughAndTheFirstPageHasNoCursor() {
        vm.load(HistoryPeriod.WEEK, HistoryFilter.NO_SHOW)
        assertEquals(listOf(Call(HistoryPeriod.WEEK, HistoryFilter.NO_SHOW, null)), repository.calls)
    }

    @Test fun loadMoreWaitsUntilTheLastVisibleRowIsWithinNineOfTheEnd() {
        repository.pageFor = { call -> if (call.cursor == null) HistoryPage(visits(20), nextCursor = "c1") else HistoryPage(visits(5, "w")) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.calls.clear()
        vm.loadMoreIfNeeded("v10")
        vm.loadMoreIfNeeded("missing")
        vm.loadMoreIfNeeded(null)
        assertTrue(repository.calls.isEmpty())
        vm.loadMoreIfNeeded("v11")
        assertEquals(listOf(Call(HistoryPeriod.MONTH, HistoryFilter.ALL, "c1")), repository.calls)
        assertEquals(25, vm.items.size)
        assertNull(vm.cursor)
    }

    @Test fun loadMoreAppendsWithoutDuplicatesAndReplacesCursorAndStats() {
        repository.pageFor = { call ->
            if (call.cursor == null) HistoryPage(visits(3), nextCursor = "c1", stats = HistoryStats(1, 2, 300))
            else HistoryPage(listOf(visit("v2"), visit("w0")), nextCursor = "c2", stats = HistoryStats(4, 5, 600))
        }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        vm.loadMoreIfNeeded("v2")
        assertEquals(listOf("v0", "v1", "v2", "w0"), vm.items.map { it.id })
        assertEquals("c2", vm.cursor)
        assertEquals(HistoryStats(4, 5, 600), vm.stats)
    }

    @Test fun loadMoreDoesNothingWithoutACursor() {
        repository.pageFor = { HistoryPage(visits(3)) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.calls.clear()
        vm.loadMoreIfNeeded("v2")
        assertTrue(repository.calls.isEmpty())
    }

    @Test fun loadMoreDoesNothingWhileALoadRuns() {
        repository.pageFor = { HistoryPage(visits(3), nextCursor = "c1") }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.gate = CompletableDeferred()
        assertNotNull(vm.refresh())
        assertTrue(vm.loading)
        repository.calls.clear()
        vm.loadMoreIfNeeded("v2")
        assertTrue(repository.calls.isEmpty())
    }

    @Test fun daysGroupVisitsByDayInOrderAndEmptyAndRefreshingFollowTheSpinner() {
        assertTrue(vm.showsEmpty)
        assertFalse(vm.refreshing)
        repository.pageFor = { HistoryPage(listOf(visit("a", day = 21), visit("b", day = 21, hour = 9), visit("c", day = 20))) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        assertEquals(listOf(listOf("a", "b"), listOf("c")), vm.days.values.map { days -> days.map { it.id } })
        assertFalse(vm.showsEmpty)
        repository.gate = CompletableDeferred()
        vm.refresh()
        assertTrue(vm.loading)
        assertTrue(vm.refreshing)
        assertFalse(vm.showsEmpty)
    }

    @Test fun emptyListWhileLoadingIsNeitherEmptyNorRefreshing() {
        repository.gate = CompletableDeferred()
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        assertTrue(vm.loading)
        assertFalse(vm.showsEmpty)
        assertFalse(vm.refreshing)
    }

    @Test fun changingPeriodEmptiesTheListAndCursorButKeepsTheStatsUntilTheAnswer() {
        repository.pageFor = { HistoryPage(visits(3), nextCursor = "c1", stats = HistoryStats(7, 1, 700)) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.gate = CompletableDeferred()
        vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)
        assertTrue(vm.items.isEmpty())
        assertNull(vm.cursor)
        assertEquals(HistoryStats(7, 1, 700), vm.stats)
        assertTrue(vm.loading)
    }

    @Test fun anOlderAnswerArrivingAfterANewerLoadIsNotApplied() {
        repository.pageFor = { call -> HistoryPage(listOf(visit(call.period.name))) }
        val first = CompletableDeferred<Unit>()
        val second = CompletableDeferred<Unit>()
        repository.gate = first
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.gate = second
        vm.load(HistoryPeriod.WEEK, HistoryFilter.ALL)
        first.complete(Unit)
        assertTrue(vm.items.isEmpty())
        assertTrue("The older answer must not clear the newer spinner", vm.loading)
        second.complete(Unit)
        assertEquals(listOf("WEEK"), vm.items.map { it.id })
        assertFalse(vm.loading)
        assertEquals(1, merged.size)
    }

    @Test fun resetEmptiesEverythingButKeepsPeriodAndFilter() {
        repository.pageFor = { HistoryPage(visits(3), nextCursor = "c1", stats = HistoryStats(7, 1, 700)) }
        vm.load(HistoryPeriod.WEEK, HistoryFilter.DONE)
        assertTrue(store.loaded)
        store.reset()
        assertTrue(vm.items.isEmpty())
        assertNull(vm.cursor)
        assertEquals(HistoryStats(), vm.stats)
        assertFalse(vm.loading)
        assertFalse(store.loaded)
        repository.calls.clear()
        vm.refresh()
        assertEquals(listOf(Call(HistoryPeriod.WEEK, HistoryFilter.DONE, null)), repository.calls)
    }

    @Test fun anAnswerInFlightAtResetIsNeverApplied() {
        repository.pageFor = { HistoryPage(visits(3)) }
        val gate = CompletableDeferred<Unit>()
        repository.gate = gate
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        store.reset()
        gate.complete(Unit)
        assertTrue(vm.items.isEmpty())
        assertTrue(merged.isEmpty())
    }

    @Test fun noteSavedUpdatesOnlyTheMatchingRow() {
        repository.pageFor = { HistoryPage(visits(2)) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        store.noteSaved("v1", "New note")
        assertEquals(listOf("", "New note"), vm.items.map { it.note })
    }

    @Test fun eventLooksUpAnIdInTheLoadedRows() {
        repository.pageFor = { HistoryPage(visits(2)) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        assertEquals("v1", vm.event("v1")?.id)
        assertNull(vm.event("missing"))
        assertNull(vm.event(null))
    }

    @Test fun theBookingsCallbackResultDecidesWhetherHistoryCountsAsLoaded() {
        repository.pageFor = { HistoryPage(visits(2), monthDone = 3) }
        canMerge = false
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        assertEquals(2, vm.items.size)
        assertFalse(store.loaded)
        canMerge = true
        vm.refresh()
        assertTrue(store.loaded)
        assertEquals(2, merged.size)
    }

    @Test fun aFailureIsReportedAndKeepsTheList() {
        repository.pageFor = { HistoryPage(visits(2)) }
        vm.load(HistoryPeriod.MONTH, HistoryFilter.ALL)
        repository.fails = true
        vm.refresh()
        assertEquals(1, requests.reported.size)
        assertEquals(2, vm.items.size)
        assertFalse(vm.loading)
    }
}
