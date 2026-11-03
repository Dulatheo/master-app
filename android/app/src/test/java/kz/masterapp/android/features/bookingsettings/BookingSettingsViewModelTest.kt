package kz.masterapp.android.features.bookingsettings

import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.BookingSettingsStore
import kz.masterapp.android.support.FakeBookingSettingsRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel and the store over fakes: the switch values, which repository call each action makes
 * and what the store applies. Request order, the retry, the busy lock and the sign-out races are pinned
 * in `BookingSettingsBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class BookingSettingsViewModelTest {
    private val repository = FakeBookingSettingsRepository()
    private val requests = FakeRequestCoordinator()
    private val router = AppRouter()
    private val monthDone = mutableListOf<Int>()
    private lateinit var store: BookingSettingsStore
    private lateinit var vm: BookingSettingsViewModel

    @Before fun setup() {
        store = BookingSettingsStore(requests, repository) { monthDone.add(it) }
        vm = BookingSettingsViewModel(store, requests, router)
    }

    @Test fun withThePageOffTheLinkIsNotSharedAndBookingSettingsOpenWithANotice() {
        repository.page = BookingPage("slug", enabled = false)
        loaded()
        router.tab = 1
        router.route = "client"
        assertNull(vm.shareableLink())
        assertEquals(4, router.tab)
        assertEquals("main", router.route)
        assertTrue(router.bookingSettingsScreen)
        assertEquals(listOf("android.enableBookingLink"), requests.notices)
    }

    @Test fun withThePageOffTheQrIsNotOpened() {
        repository.page = BookingPage("slug", enabled = false)
        loaded()
        vm.openQr()
        assertFalse(router.showBookingQr)
        assertTrue(router.bookingSettingsScreen)
    }

    @Test fun withThePageOnTheLinkIsSharedAndTheQrOpens() {
        repository.page = BookingPage("slug", enabled = true)
        loaded()
        assertEquals(store.link, vm.shareableLink())
        vm.openQr()
        assertTrue(router.showBookingQr)
        assertFalse(router.bookingSettingsScreen)
        assertTrue(requests.notices.isEmpty())
    }

    private fun loaded() {
        store.loadPage()
        store.loadCustomServices()
        repository.calls.clear()
    }

    @Test fun theSwitchesFollowThePage() {
        repository.page = BookingPage("slug", enabled = true, autoConfirm = false, clientsOnly = true)
        loaded()
        assertTrue(vm.enabled)
        assertFalse(vm.autoConfirm)
        assertTrue(vm.clientsOnly)
    }

    @Test fun withoutAPageEverySwitchIsOff() {
        assertFalse(vm.enabled)
        assertFalse(vm.autoConfirm)
        assertFalse(vm.clientsOnly)
    }

    @Test fun eachSetterSendsOneFieldAndDoesNotApplyTheAnswer() {
        loaded()
        vm.setEnabled(true)
        vm.setAutoConfirm(false)
        vm.setClientsOnly(true)
        assertEquals(listOf("setPage", "setPage", "setPage"), repository.calls)
        assertEquals(listOf(PageSetting(enabled = true), PageSetting(autoConfirm = false), PageSetting(clientsOnly = true)), repository.settings)
        assertEquals(BookingPage("slug"), store.page)
        assertFalse(vm.enabled)
    }

    @Test fun busyIsForwardedFromTheCoordinator() {
        assertFalse(vm.busy)
        requests.busy = true
        assertTrue(vm.busy)
    }

    @Test fun loadingThePageAppliesItAndReportsMonthDone() {
        repository.monthDone = 12
        val job = store.loadPage()
        assertNotNull(job)
        assertEquals(BookingPage("slug"), store.page)
        assertEquals(listOf(12), monthDone)
        assertTrue(store.pageLoaded)
        assertEquals("https://example.test/book/slug", store.link)
    }

    @Test fun loadingServicesAppliesThemAndMarksThemLoaded() {
        repository.services = listOf(CustomService("s1", "Nails"))
        store.loadCustomServices()
        assertEquals(listOf(CustomService("s1", "Nails")), store.customServices)
        assertTrue(store.servicesLoaded)
    }

    @Test fun aFailedLoadIsReportedAndKeepsTheData() {
        loaded()
        repository.fails = true
        store.loadPage()
        assertEquals(1, requests.reported.size)
        assertEquals(BookingPage("slug"), store.page)
    }

    @Test fun aFailedSaveIsReported() {
        loaded()
        repository.fails = true
        vm.setEnabled(true)
        assertEquals(1, requests.reported.size)
    }

    @Test fun aStoreWithoutARepositoryDoesNothingOnLoadAndReportsASave() {
        val bare = BookingSettingsStore(requests, null) { fail("No month count without a repository") }
        assertNull(bare.loadPage())
        assertNull(bare.loadCustomServices())
        assertNull(bare.link)
        bare.setEnabled(true)
        bare.addCustomService("Nails") { fail("No callback without a repository") }
        assertEquals(2, requests.reported.size)
    }

    @Test fun addingTrimsAppendsReplacesTheSameIdAndCallsBack() {
        repository.services = listOf(CustomService("created", "Old"), CustomService("s2", "Other"))
        loaded()
        var added: CustomService? = null
        store.addCustomService("  Nails ") { added = it }
        assertEquals(listOf("create:Nails"), repository.calls)
        assertEquals(CustomService("created", "Nails"), added)
        assertEquals(listOf("s2", "created"), store.customServices.map { it.id })
        assertEquals("Nails", store.customServices.last().name)
    }

    @Test fun deletingRemovesTheEntry() {
        repository.services = listOf(CustomService("s1", "A"), CustomService("s2", "B"))
        loaded()
        store.deleteCustomService("s1")
        assertEquals(listOf("delete:s1"), repository.calls)
        assertEquals(listOf("s2"), store.customServices.map { it.id })
    }

    @Test fun aFailedDeleteKeepsTheEntry() {
        repository.services = listOf(CustomService("s1", "A"))
        loaded()
        repository.fails = true
        store.deleteCustomService("s1")
        assertEquals(1, requests.reported.size)
        assertEquals(listOf("s1"), store.customServices.map { it.id })
    }

    @Test fun aResetDuringACreateSkipsTheInsertButStillCallsBack() {
        loaded()
        repository.onCall = { if (it == "create:Nails") store.reset() }
        val added = mutableListOf<CustomService>()
        store.addCustomService("Nails") { added.add(it) }
        assertTrue(store.customServices.isEmpty())
        assertEquals(listOf(CustomService("created", "Nails")), added)
    }

    @Test fun aResetDuringADeleteLeavesTheListAlone() {
        repository.services = listOf(CustomService("s1", "A"))
        loaded()
        repository.onCall = { if (it == "delete:s1") store.reset() }
        store.deleteCustomService("s1")
        assertTrue(store.customServices.isEmpty())
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun resetClearsTheDataAndTheLoadedFlags() {
        repository.services = listOf(CustomService("s1", "A"))
        loaded()
        store.reset()
        assertNull(store.page)
        assertNull(store.link)
        assertTrue(store.customServices.isEmpty())
        assertFalse(store.pageLoaded)
        assertFalse(store.servicesLoaded)
        assertFalse(vm.enabled)
    }
}
