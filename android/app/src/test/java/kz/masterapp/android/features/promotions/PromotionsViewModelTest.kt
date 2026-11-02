package kz.masterapp.android.features.promotions

import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.support.FakePromotionsRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: sections, which repository call each action makes and
 * which banner follows. Request order, the retry and the busy lock are pinned in `PromotionsBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class PromotionsViewModelTest {
    private val repository = FakePromotionsRepository()
    private val requests = FakeRequestCoordinator()
    private lateinit var store: PromotionsStore
    private lateinit var vm: PromotionsViewModel
    private fun promo(id: String, from: String, to: String, stopped: Boolean = false) =
        Promotion(id, "Promo $id", "percent", 10, from, to, stopped)
    private val input = PromotionInput("Autumn", "percent", 15, "2026-11-02", "2026-12-01")

    @Before fun setup() {
        store = PromotionsStore(requests, repository)
        vm = PromotionsViewModel(store, requests)
        repository.promotions = listOf(
            promo("late", "2026-10-20", "2026-11-30"),
            promo("early", "2026-10-01", "2026-11-30"),
            promo("tie", "2026-10-20", "2026-11-30"),
            promo("soon", "2026-11-10", "2026-11-20"),
            promo("done", "2026-09-01", "2026-09-30"),
            promo("stopped", "2026-10-01", "2026-11-30", stopped = true))
    }

    private fun loaded() {
        vm.load()
        repository.calls.clear()
    }

    @Test fun itemsAreFilteredByStatusAndSortedByStartKeepingTheListOrderOnTies() {
        loaded()
        assertEquals(listOf("early", "late", "tie"), vm.items("active").map { it.id })
        assertEquals(listOf("soon"), vm.items("planned").map { it.id })
        assertEquals(listOf("stopped", "done").sorted(), vm.items("finished").map { it.id }.sorted())
        assertEquals(listOf("done", "stopped"), vm.items("finished").map { it.id })
    }

    @Test fun statusAndEmptinessFollowTheStoresDay() {
        assertTrue(vm.isEmpty)
        loaded()
        assertFalse(vm.isEmpty)
        assertEquals("2026-11-02", vm.today)
        assertEquals("active", vm.status(repository.promotions.first { it.id == "late" }))
        repository.today = "2026-12-15"
        vm.load()
        assertEquals("finished", vm.status(repository.promotions.first { it.id == "late" }))
    }

    @Test fun loadSetsTheItemsAndTheServersDay() {
        repository.today = "2026-11-05"
        vm.load()
        assertEquals(6, store.items.size)
        assertEquals("2026-11-05", store.today)
        assertEquals(listOf("list"), repository.calls)
    }

    @Test fun savingCallsTheRepositoryAppendsTheAnswerAndBannersAfterTheCallback() {
        loaded()
        val order = mutableListOf<String>()
        vm.save(null, input) { order.add("callback:" + requests.banners.size) }
        assertEquals(listOf("save:new"), repository.calls)
        assertEquals(listOf(input), repository.inputs)
        assertEquals("created", store.items.last().id)
        assertEquals(listOf("callback:0"), order)
        assertEquals(listOf("banner.promotionSaved"), requests.banners)
    }

    @Test fun editingReplacesTheItemAtTheEnd() {
        loaded()
        vm.save("early", input) {}
        assertEquals(listOf("save:early"), repository.calls)
        assertEquals("early", store.items.last().id)
        assertEquals(6, store.items.size)
    }

    @Test fun stopReplacesInPlaceAndDeleteRemoves() {
        loaded()
        vm.stop("early") {}
        assertEquals(listOf("stop:early"), repository.calls)
        assertTrue(store.items.first { it.id == "early" }.stopped)
        assertEquals(store.items.map { it.id }, repository.promotions.map { it.id })
        vm.delete("late") {}
        assertEquals(listOf("stop:early", "delete:late"), repository.calls)
        assertNull(store.items.find { it.id == "late" })
        assertEquals(listOf("banner.promotionStopped", "banner.promotionDeleted"), requests.banners)
    }

    @Test fun aFailedSaveIsReportedWithoutCallbackOrBanner() {
        loaded()
        repository.fails = true
        vm.save(null, input) { fail("No callback after a failure") }
        assertEquals(1, requests.reported.size)
        assertTrue(requests.banners.isEmpty())
        assertEquals(6, store.items.size)
    }

    @Test fun stoppingAnUnknownIdLeavesTheListUnchanged() {
        loaded()
        val before = store.items
        vm.stop("missing") {}
        assertEquals(before, store.items)
    }

    @Test fun resetEmptiesTheListAndKeepsTheDay() {
        repository.today = "2026-11-05"
        loaded()
        store.reset()
        assertTrue(vm.isEmpty)
        assertEquals("2026-11-05", vm.today)
    }

    @Test fun aStoreWithoutARepositoryDoesNothingOnLoad() {
        val bare = PromotionsStore(requests, null)
        assertNull(bare.load())
        assertTrue(bare.items.isEmpty())
    }

    @Test fun aSaveWithoutARepositoryReportsTheServerError() {
        val bare = PromotionsStore(requests, null)
        bare.save(null, input) { fail("No callback") }
        assertEquals(1, requests.reported.size)
    }

    @Test fun onReturnsTheCoveringPromotionsOldestFirstThenById() {
        loaded()
        assertEquals(listOf("early", "late", "tie"), store.on("2026-11-02").map { it.id })
        assertEquals(listOf("early", "late", "tie", "soon"), store.on("2026-11-15").map { it.id })
    }
}
