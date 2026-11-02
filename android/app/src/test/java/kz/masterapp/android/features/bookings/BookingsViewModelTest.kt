package kz.masterapp.android.features.bookings

import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.HistoryStore
import kz.masterapp.android.support.FakeBookingsRepository
import kz.masterapp.android.support.FakeClientsRepository
import kz.masterapp.android.support.FakeHistoryRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: the banner keys and their order, the note save, the merge
 * rules for Home, a day, visits and a history page, and the lookups the appointment sheet makes.
 * Request order, the busy lock, the reload and sign-out races are pinned in `BookingsBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BookingsViewModelTest {
    private val repository = FakeBookingsRepository()
    private val requests = FakeRequestCoordinator()
    private val historyRepository = FakeHistoryRepository()
    private val clientsRepository = FakeClientsRepository()
    private val noted = mutableListOf<Pair<String, String>>()
    private lateinit var store: BookingsStore
    private lateinit var history: HistoryStore
    private lateinit var clients: ClientsStore
    private lateinit var vm: BookingsViewModel

    private fun booking(id: String, day: String = "2026-10-20", hour: Int = 10, status: String = "scheduled", clientId: String? = "c", kind: String = "booking", note: String = "") =
        Event(id, kind, clientId = clientId, start = "${day}T%02d:00:00Z".format(hour), end = "${day}T%02d:30:00Z".format(hour), status = status, note = note)

    @Before fun setup() {
        store = BookingsStore(requests, repository) { id, text -> noted.add(id to text) }
        history = HistoryStore(requests, historyRepository) { store.applyHistory(it) }
        clients = ClientsStore(requests, clientsRepository)
        vm = BookingsViewModel(store, history, clients, requests)
    }

    @Test fun cancelShowsItsBannerBeforeTheCallback() {
        val order = mutableListOf<String>()
        vm.cancel(booking("a")) { order.add("done:${requests.banners.size}") }
        assertEquals(listOf("cancel:a"), repository.calls)
        assertEquals(listOf("done:1"), order)
        assertEquals(listOf("banner.appointmentCancelled"), requests.banners)
    }

    @Test fun confirmShowsNoBanner() {
        vm.confirm(booking("a"))
        assertEquals(listOf("confirm:a"), repository.calls)
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun noShowRestoreDoneAndRestoreEachShowTheirOwnBannerBeforeTheCallback() {
        val order = mutableListOf<String>()
        vm.markNoShow(booking("a")) { order.add("noShow:${requests.banners.size}") }
        vm.restoreDone(booking("a")) { order.add("restoreDone:${requests.banners.size}") }
        vm.restore(booking("b")) { order.add("restore:${requests.banners.size}") }
        assertEquals(listOf("noShow:a:true", "noShow:a:false", "restore:b"), repository.calls)
        assertEquals(listOf("noShow:1", "restoreDone:2", "restore:3"), order)
        assertEquals(listOf("banner.noShowMarked", "banner.statusChanged", "banner.appointmentRestored"), requests.banners)
    }

    @Test fun aFailedActionRunsNoCallbackAndShowsNoBanner() {
        repository.fails = true
        vm.cancel(booking("a")) { fail("Not saved") }
        assertTrue(requests.banners.isEmpty())
        assertEquals(1, requests.reported.size)
    }

    @Test fun aNoteIsTrimmedAndBothListsGetItBeforeTheEditorClosesAndTheBannerShows() {
        store.applyHome("2026-10-20", listOf(booking("a"), booking("b")))
        val order = mutableListOf<String>()
        vm.saveNote(booking("a"), "  New note  ", removed = false) { order.add("close:${requests.banners.size}") }
        assertEquals(listOf("note:a:New note"), repository.calls)
        assertEquals("New note", store.events.first { it.id == "a" }.note)
        assertEquals("", store.events.first { it.id == "b" }.note)
        assertEquals(listOf("a" to "New note"), noted)
        assertEquals(listOf("close:0"), order)
        assertEquals(listOf("banner.noteSaved"), requests.banners)
    }

    @Test fun aClearedNoteShowsTheDeletedBanner() {
        vm.saveNote(booking("a", note = "old"), "   ", removed = true) {}
        assertEquals(listOf("note:a:"), repository.calls)
        assertEquals(listOf("banner.noteDeleted"), requests.banners)
    }

    @Test fun aFailedNoteChangesNeitherListAndDoesNotClose() {
        store.applyHome("2026-10-20", listOf(booking("a")))
        repository.fails = true
        vm.saveNote(booking("a"), "x", removed = false) { fail("Not saved") }
        assertEquals("", store.events.single().note)
        assertTrue(noted.isEmpty())
        assertTrue(requests.banners.isEmpty())
        assertEquals(1, requests.reported.size)
    }

    @Test fun historyIsIgnoredBeforeHomeAndMonthDoneAlwaysApplies() {
        assertFalse(store.applyHistory(HistoryPage(listOf(booking("h")), monthDone = 4)))
        assertTrue(store.events.isEmpty())
        assertEquals(0, store.monthDone)
        store.setMonthDone(9)
        assertEquals(9, store.monthDone)
        store.applyHome("2026-10-20", emptyList())
        assertTrue(store.applyHistory(HistoryPage(listOf(booking("h")), monthDone = 4)))
        assertEquals(listOf("h"), store.events.map { it.id })
        assertEquals(4, store.monthDone)
    }

    @Test fun aHomeAnswerKeepsAPendingRowOfThatDayButADayAnswerDropsIt() {
        val pending = booking("p", status = "pending", hour = 12)
        val cancelled = booking("x", status = "cancelled", hour = 13)
        val other = booking("o", day = "2026-10-21")
        store.applyHome("2026-10-20", listOf(pending, cancelled, other))
        store.applyHome("2026-10-20", listOf(booking("a")))
        assertEquals(setOf("a", "p", "x", "o"), store.events.map { it.id }.toSet())
        store.applyDay("2026-10-20", listOf(booking("a")))
        assertEquals(setOf("a", "x", "o"), store.events.map { it.id }.toSet())
    }

    @Test fun aHomeAnswerReplacesThatDaysScheduledBookingsAndBreaks() {
        store.applyHome("2026-10-20", listOf(booking("a"), booking("br", kind = "break", clientId = null)))
        store.applyHome("2026-10-20", listOf(booking("b")))
        assertEquals(listOf("b"), store.events.map { it.id })
    }

    @Test fun aDayAnswerIsIgnoredBeforeHome() {
        store.applyDay("2026-10-20", listOf(booking("a")))
        assertTrue(store.events.isEmpty())
        assertFalse(store.loaded)
    }

    @Test fun visitsReplaceOnlyThatClientsBookingsWithoutDeduplicating() {
        store.applyHome("2026-10-20", listOf(booking("a", clientId = "c"), booking("br", kind = "break", clientId = "c"), booking("d", clientId = "other")))
        repository.visits = mapOf("c" to listOf(booking("v", day = "2026-10-01"), booking("v", day = "2026-10-01")))
        store.loadClientVisits("c")
        assertEquals(listOf("br", "d", "v", "v"), store.events.map { it.id })
    }

    @Test fun visitsAreIgnoredBeforeHomeAndAFailureIsReported() {
        repository.visits = mapOf("c" to listOf(booking("v")))
        store.loadClientVisits("c")
        assertTrue(store.events.isEmpty())
        store.applyHome("2026-10-20", emptyList())
        repository.fails = true
        store.loadClientVisits("c")
        assertEquals(1, requests.reported.size)
    }

    @Test fun theEventIsFoundInTheBookingListThenInTheHistoryList() {
        // A history store that does not merge into the booking list, so "h" lives only in history.
        val historyOnly = HistoryStore(requests, historyRepository) { false }
        val lookup = BookingsViewModel(store, historyOnly, clients, requests)
        store.applyHome("2026-10-20", listOf(booking("a", note = "bookings")))
        historyRepository.pageFor = { HistoryPage(listOf(booking("h", day = "2026-09-01"), booking("a", note = "history"))) }
        historyOnly.load()
        assertNull(store.events.firstOrNull { it.id == "h" })
        assertEquals("h", lookup.event("h")!!.id)
        assertEquals("The booking list wins over history", "bookings", lookup.event("a")!!.note)
        assertNull(lookup.event("zzz"))
    }

    @Test fun theLastNotedVisitIsTheLatestEarlierFinishedBookingWithANote() {
        val future = booking("f", day = "2099-01-01", clientId = "c")
        store.applyHome("2020-10-20", listOf(booking("old", day = "2020-10-01", note = "first"), booking("new", day = "2020-10-10", note = "second"),
            booking("plain", day = "2020-10-15"), booking("cancelled", day = "2020-10-16", status = "cancelled", note = "x"),
            booking("other", day = "2020-10-17", clientId = "z", note = "y"), future))
        assertEquals("new", vm.lastNotedVisit(future)!!.id)
        assertNull(vm.lastNotedVisit(booking("none", day = "2020-09-01", clientId = "nobody")))
    }

    @Test fun theClientNoteIsTrimmedAndBlankIsNull() {
        clientsRepository.clients = listOf(Client(id = "c", name = "A", phone = "+77010000001", note = "  Prefers mornings "), Client(id = "d", name = "B", phone = "+77010000002", note = "  "))
        clients.load()
        assertEquals("Prefers mornings", vm.aboutClient(booking("a", clientId = "c")))
        assertNull(vm.aboutClient(booking("a", clientId = "d")))
        assertNull(vm.aboutClient(booking("a", clientId = null)))
    }

    @Test fun onlyAFutureVisitLoadsTheClientsVisits() {
        vm.loadVisitsFor(booking("past", day = "2020-01-01"))
        assertTrue(repository.calls.isEmpty())
        vm.loadVisitsFor(booking("future", day = "2099-01-01"))
        vm.loadVisitsFor(booking("noClient", day = "2099-01-01", clientId = null))
        assertEquals(listOf("visits:c"), repository.calls)
    }

    @Test fun withoutARepositoryVisitsReturnNullAndASaveReportsTheServerError() {
        val offline = BookingsStore(requests, null) { _, _ -> }
        assertNull(offline.loadClientVisits("c"))
        offline.cancel("a")
        assertEquals("android.serverInvalid", (requests.reported.single() as ApiFailure).key)
    }

    @Test fun resetEmptiesTheListAndTheMonthCount() {
        store.applyHome("2026-10-20", listOf(booking("a")))
        store.setMonthDone(5)
        store.reset()
        assertTrue(store.events.isEmpty())
        assertEquals(0, store.monthDone)
        assertFalse(store.loaded)
        assertFalse(store.applyHistory(HistoryPage(listOf(booking("h")))))
    }
}
