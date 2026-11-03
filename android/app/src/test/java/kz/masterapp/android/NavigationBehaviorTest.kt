package kz.masterapp.android

import android.app.Application
import androidx.lifecycle.ViewModelStore
import androidx.test.core.app.ApplicationProvider
import kz.masterapp.android.features.bookingsettings.BookingSettingsViewModel
import kz.masterapp.android.features.clients.ClientsViewModel
import kz.masterapp.android.features.schedule.ScheduleViewModel
import kz.masterapp.android.support.openBooking
import kz.masterapp.core.*
import org.junit.After
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The navigation through the real dependencies, offline (no server is needed to move between screens): the
 * tab bar's effects, the booking link with the page off, opening the booking form and opening a client.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NavigationBehaviorTest {
    private val store = ViewModelStore()
    private lateinit var dependencies: AppDependencies
    private val router get() = dependencies.router
    private val client = Client(id = "c1", name = "Anna", phone = "+77010000001")

    @Before fun setup() {
        val app = AppViewModel(ApplicationProvider.getApplicationContext<Application>(), MemorySessionStore(), "")
        store.put("app", app)
        dependencies = app.dependencies
    }

    @After fun teardown() { store.clear() }

    private fun scheduleVm() = ScheduleViewModel(dependencies.schedule, dependencies.bookings, dependencies.breaks, dependencies.newAppointment,
        dependencies.clients, dependencies.session, dependencies.profile)

    /** What the tab bar does on a tap. */
    private fun tapTab(vm: ScheduleViewModel, index: Int) {
        if (index == 1 && router.tab != 1) vm.resetScheduleDay()
        router.selectTab(index)
    }

    @Test fun openingTheScheduleTabShowsTodayAndReturnsToTheMainRoute() {
        val vm = scheduleVm()
        vm.scheduleDay = today().plusDays(4).toString()
        router.route = "client"
        tapTab(vm, 1)
        assertEquals(today().toString(), vm.scheduleDay)
        assertEquals(1, router.tab)
        assertEquals("main", router.route)
        // Tapping the open tab again keeps the day the master moved to.
        vm.scheduleDay = today().plusDays(2).toString()
        tapTab(vm, 1)
        assertEquals(today().plusDays(2).toString(), vm.scheduleDay)
    }

    @Test fun anyTabButMoreClosesTheMoreScreens() {
        val vm = scheduleVm()
        router.tab = 4
        router.bookingSettingsScreen = true; router.historyScreen = true; router.groupsScreen = true; router.promotionsScreen = true
        tapTab(vm, 4)
        assertTrue(router.groupsScreen)
        tapTab(vm, 0)
        assertFalse(router.bookingSettingsScreen)
        assertFalse(router.historyScreen)
        assertFalse(router.groupsScreen)
        assertFalse(router.promotionsScreen)
    }

    @Test fun theBookingLinkWithThePageOffOpensBookingSettingsAndShowsTheNotice() {
        val settings = BookingSettingsViewModel(dependencies.bookingSettings, dependencies.session, router)
        router.tab = 1
        router.route = "welcome"
        assertNull(settings.shareableLink())
        assertEquals(4, router.tab)
        assertEquals("main", router.route)
        assertTrue(router.bookingSettingsScreen)
        assertEquals("android.enableBookingLink", dependencies.session.notice)
        settings.openQr()
        assertFalse(router.showBookingQr)
    }

    @Test fun openingTheBookingFormSetsTheDraftBeforeTheRoute() {
        dependencies.newAppointment.update { it.copy(note = "old") }
        dependencies.openBooking(client, services = listOf(Service(id = "s1", name = "Manicure")))
        assertEquals(client, dependencies.newAppointment.draft.client)
        assertEquals("", dependencies.newAppointment.draft.note)
        assertEquals("booking", router.route)
    }

    @Test fun aClientsBookingButtonStartsTheDraftThenTheRouteOpensTheForm() {
        val vm = ClientsViewModel(dependencies.clients, dependencies.bookings, dependencies.newAppointment, dependencies.session)
        vm.startBooking(client)
        assertEquals("main", router.route)
        router.openBooking()
        assertEquals(client, dependencies.newAppointment.draft.client)
        assertEquals("booking", router.route)
    }

    @Test fun openingAClientFromTheListSelectsItAndShowsTheCard() {
        router.tab = 2
        router.openClient(client.id)
        assertEquals(client.id, router.selectedClient)
        assertEquals("client", router.route)
        assertEquals(2, router.tab)
    }
}
