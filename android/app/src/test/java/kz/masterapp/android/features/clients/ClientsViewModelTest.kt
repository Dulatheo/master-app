package kz.masterapp.android.features.clients

import kotlinx.coroutines.CompletableDeferred
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.support.FakeBookingsRepository
import kz.masterapp.android.support.FakeClientsRepository
import kz.masterapp.android.support.FakeNewAppointmentRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: filters, counts, which repository call each action makes
 * and which banner follows. Request order and the busy lock are pinned in `ClientsBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ClientsViewModelTest {
    private val repository = FakeClientsRepository()
    private val requests = FakeRequestCoordinator()
    private lateinit var store: ClientsStore
    private val bookingsRepository = FakeBookingsRepository()
    private lateinit var bookings: BookingsStore
    private lateinit var newAppointment: NewAppointmentStore
    private var profile: Profile? = null
    private lateinit var vm: ClientsViewModel
    private val aigerim = Client(id = "a", name = "Aigerim Bekova", phone = "+77010000001", group = "new", note = "Prefers mornings")
    private val dana = Client(id = "d", name = "Dana Sultan", phone = "+77010000002", group = "regular")
    private val mira = Client(id = "m", name = "Mira Ten", phone = "+77010000003")
    private val blocked = Client(id = "b", name = "Blocked Person", phone = "+77010000004", blocked = true)

    @Before fun setup() {
        store = ClientsStore(requests, repository)
        bookings = BookingsStore(requests, bookingsRepository) { _, _ -> }
        newAppointment = NewAppointmentStore(requests, FakeNewAppointmentRepository()) { profile }
        vm = ClientsViewModel(store, bookings, newAppointment, requests)
        repository.clients = listOf(aigerim, dana, mira, blocked)
    }

    private fun visit(id: String, clientId: String, kind: String = "booking") =
        Event(id, kind, clientId = clientId, start = "2026-10-20T10:00:00Z", end = "2026-10-20T10:30:00Z", status = "scheduled")

    @Test fun startBookingOpensADraftForTheClientToday() {
        val manicure = Service(id = "s1", name = "Manicure")
        vm.startBooking(aigerim, listOf(manicure))
        assertEquals(aigerim, newAppointment.draft.client)
        assertEquals(today().toString(), newAppointment.draft.day)
        assertNull(newAppointment.draft.start)
        assertEquals(listOf(manicure), newAppointment.draft.services)
        vm.startBooking(dana)
        assertEquals(dana, newAppointment.draft.client)
        assertTrue(newAppointment.draft.services.isEmpty())
    }

    @Test fun visitsAreTheOpenClientsBookingsAndLoadVisitsFillsThem() {
        bookings.applyHome("2026-10-20", listOf(visit("x", "a"), visit("y", "d"), visit("br", "a", kind = "break")))
        assertEquals(listOf("x"), vm.visits("a").map { it.id })
        bookingsRepository.visits = mapOf("a" to listOf(visit("v1", "a"), visit("v2", "a")))
        vm.loadVisits("a")
        assertEquals(listOf("v1", "v2"), vm.visits("a").map { it.id })
        assertEquals(listOf("y"), vm.visits("d").map { it.id })
        assertEquals(listOf("visits:a"), bookingsRepository.calls)
    }

    private fun loaded() {
        vm.load()
        assertTrue(vm.loaded)
        repository.calls.clear()
    }

    @Test fun filtersShowEveryoneNotBlockedOneGroupOrTheBlocked() {
        loaded()
        assertEquals(listOf("a", "d", "m"), vm.visibleClients("all", "").map { it.id })
        assertEquals(listOf("a"), vm.visibleClients("new", "").map { it.id })
        assertEquals(listOf("b"), vm.visibleClients("blocked", "").map { it.id })
    }

    @Test fun searchMatchesNamesIgnoringCaseAndPhoneDigitsButNotLettersWithDigits() {
        loaded()
        assertEquals(listOf("m"), vm.visibleClients("all", "  mira ").map { it.id })
        assertEquals(listOf("d"), vm.visibleClients("all", "0002").map { it.id })
        assertEquals(listOf("d"), vm.visibleClients("all", "+7 (701) 000 00 02").map { it.id })
        assertTrue(vm.visibleClients("all", "a0002").isEmpty())
    }

    @Test fun countsFallBackToTheRosterUntilTheServerSendsThem() {
        loaded()
        assertEquals(3, vm.count("all"))
        assertEquals(1, vm.count("regular"))
        assertEquals(1, vm.count("blocked"))
        repository.counts = ClientGroupCounts(all = 40, new = 5, regular = 20, lapsed = 15, blocked = 2)
        vm.load()
        assertEquals(40, vm.count("all"))
        assertEquals(5, vm.count("new"))
        assertEquals(2, vm.count("blocked"))
    }

    @Test fun theEmptyStateNeedsAnEmptyRosterTheAllFilterAndNoSearch() {
        assertTrue(vm.showsNoClients("all", " "))
        assertFalse(vm.showsNoClients("new", ""))
        assertFalse(vm.showsNoClients("all", "x"))
        loaded()
        assertFalse(vm.showsNoClients("all", ""))
    }

    @Test fun aDuplicatePhoneIsFoundByDigitsAfterPlusSeven() {
        loaded()
        assertEquals("d", vm.duplicateOf("7010000002")?.id)
        assertNull(vm.duplicateOf("7010009999"))
    }

    @Test fun theSpinnerShowsOnlyUntilTheFirstRosterArrives() {
        val gate = CompletableDeferred<Unit>()
        repository.rosterGate = gate
        vm.load()
        assertTrue(vm.loading)
        assertFalse(vm.loaded)
        gate.complete(Unit)
        assertFalse(vm.loading)
        assertTrue(vm.loaded)
        repository.rosterGate = CompletableDeferred()
        vm.load()
        assertFalse("A refresh keeps the rows without a spinner", vm.loading)
    }

    @Test fun aFailedReadIsReportedAndChangesNothing() {
        repository.fails = true
        vm.load()
        assertEquals(1, requests.reported.size)
        assertFalse(vm.loaded)
        assertFalse(vm.loading)
        assertTrue(vm.clients.isEmpty())
    }

    @Test fun applyKeepsThresholdsThatTheListDoesNotCarryButAlwaysReplacesCounts() {
        store.apply(ClientList(listOf(mira), ClientGroupSettings(7, 3, 90, 60), ClientGroupCounts(all = 1)))
        assertEquals(7, vm.groups.newDays)
        store.apply(ClientList(listOf(mira, dana), null, null))
        assertEquals(7, vm.groups.newDays)
        assertNull(vm.counts)
        assertEquals(2, vm.clients.size)
    }

    @Test fun theCardOfAnotherClientIsIgnoredAndTheCardReplacesTheRosterRow() {
        loaded()
        repository.clients = listOf(aigerim.copy(name = "Aigerim B."), dana, mira, blocked)
        vm.loadCard("a")
        assertNotNull(vm.card("a"))
        assertNull(vm.card("d"))
        assertEquals("Aigerim B.", vm.client("a")!!.name)
        vm.loadCard("d")
        assertNull("Opening another card drops the previous one", vm.card("a"))
    }

    @Test fun resetEmptiesTheStoreButKeepsTheCard() {
        loaded()
        repository.savedGroups = ClientGroupSettings(7, 3, 90, 60)
        store.apply(ClientList(listOf(mira), ClientGroupSettings(7, 3, 90, 60), ClientGroupCounts(all = 1)))
        vm.loadCard("m")
        store.reset()
        assertTrue(vm.clients.isEmpty())
        assertFalse(vm.loaded)
        assertEquals(ClientGroupSettings.Defaults, vm.groups)
        assertNull(vm.counts)
        assertNotNull("Sign-out does not clear the card", vm.card("m"))
    }

    @Test fun aFailedSaveLeavesTheRosterAndRunsNoCallbackOrBanner() {
        loaded()
        repository.fails = true
        var saved = false
        vm.saveNote(aigerim, "x") { saved = true }
        assertFalse(saved)
        assertTrue(requests.banners.isEmpty())
        assertEquals(1, requests.reported.size)
        assertEquals(4, vm.clients.size)
    }

    @Test fun aSaveReadThatReturnsAfterSignOutIsNotApplied() {
        loaded()
        repository.onRosterRead = { store.reset() }
        var saved = false
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { saved = true }
        assertFalse(saved)
        assertTrue(vm.clients.isEmpty())
        assertFalse(vm.loaded)
        assertEquals(ClientGroupSettings.Defaults, vm.groups)
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun aGroupsSaveThatSignOutOvertookInItsPutAppliesNothing() {
        loaded()
        repository.onSaveGroups = { store.reset() }
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { fail("Dropped") }
        assertEquals(ClientGroupSettings.Defaults, vm.groups)
        assertFalse("The roster is not read after the session ended", repository.calls.contains("roster"))
    }

    @Test fun aNoteSaveWhoseCardRereadReturnsAfterSignOutUpdatesNothing() {
        loaded()
        repository.onCardRead = { store.reset() }
        vm.saveNote(aigerim, "x") { fail("Dropped") }
        assertNull(vm.card("a"))
        assertTrue(vm.clients.isEmpty())
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun aDiscountSaveWhoseCardRereadReturnsAfterSignOutUpdatesNothing() {
        loaded()
        repository.onCardRead = { store.reset() }
        vm.saveDiscount(aigerim, ClientDiscount("percent", 10, "")) { fail("Dropped") }
        assertNull(vm.card("a"))
        assertTrue(vm.clients.isEmpty())
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun noteAndDetailsSendTrimmedValuesAndTheirOwnBanners() {
        loaded()
        vm.saveNote(aigerim, "  Likes tea ") { }
        assertEquals(ClientUpdate("Aigerim Bekova", "+77010000001", "Likes tea"), repository.updates.last())
        assertEquals(listOf("update:a", "card:a"), repository.calls)
        vm.saveDetails(aigerim, "  Aigerim B. ", "+77010000009", " Note ") { }
        assertEquals(ClientUpdate("Aigerim B.", "+77010000009", "Note"), repository.updates.last())
        assertEquals(listOf("banner.noteSaved", "banner.clientUpdated"), requests.banners)
    }

    @Test fun detailsWithAnInvalidPhoneSendNothing() {
        loaded()
        vm.saveDetails(aigerim, "Aigerim", "12", "") { fail("Not saved") }
        assertTrue(repository.updates.isEmpty())
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun discountSavesAndRemovesWithTheirBannersAfterTheCallback() {
        loaded()
        val order = mutableListOf<String>()
        val discount = ClientDiscount("percent", 10, "Regular")
        vm.saveDiscount(aigerim, discount) { order.add("saved:${requests.banners.size}") }
        vm.saveDiscount(aigerim, null) { order.add("removed:${requests.banners.size}") }
        assertEquals(listOf(discount, null), repository.discounts)
        assertEquals(listOf("saved:0", "removed:1"), order)
        assertEquals(listOf("banner.discountSaved", "banner.discountRemoved"), requests.banners)
    }

    @Test fun blockingBannersAndThenReadsTheCard() {
        loaded()
        vm.setBlocked(aigerim, true)
        vm.setBlocked(aigerim, false)
        assertEquals(listOf(true, false), repository.blocks)
        assertEquals(listOf("banner.clientBlocked", "banner.clientUnblocked"), requests.banners)
        assertEquals(listOf("block:a", "card:a", "block:a", "card:a"), repository.calls)
    }

    @Test fun theAddDialogTrimsTheNameAndShowsNoBannerWhileAContactDoes() {
        loaded()
        var dismissed = 0
        vm.addClient(Client(name = "  Dana  ", phone = "+77010000005")) { dismissed++ }
        assertEquals("Dana", repository.created.last().name)
        assertEquals("+77010000005", repository.created.last().phone)
        assertTrue(requests.banners.isEmpty())
        vm.addContact(" Dina ", "7058123456") { dismissed++ }
        assertEquals("Dina", repository.created.last().name)
        assertEquals("+77058123456", repository.created.last().phone)
        assertEquals(listOf("banner.clientAdded"), requests.banners)
        assertEquals(2, dismissed)
    }

    @Test fun groupsPreviewsLeaveThresholdsAloneAndSavingBannersAfterTheCallback() {
        loaded()
        runBlockingGroups(ClientGroupSettings(14, 3, 90, 60))
        assertEquals(ClientGroupSettings.Defaults, vm.groups)
        repository.savedGroups = ClientGroupSettings(21, 3, 90, 60)
        runBlockingGroups(null)
        assertEquals(21, vm.groups.newDays)
        var banners = -1
        vm.saveGroups(ClientGroupSettings(7, 3, 90, 60)) { banners = requests.banners.size }
        assertEquals(0, banners)
        assertEquals(listOf("banner.settingsSaved"), requests.banners)
        assertEquals(7, vm.groups.newDays)
        assertTrue("The roster is re-read because it was loaded", repository.calls.last() == "roster")
    }

    private fun runBlockingGroups(preview: ClientGroupSettings?) {
        kotlinx.coroutines.runBlocking { vm.groupsPage(preview) }
    }
}
