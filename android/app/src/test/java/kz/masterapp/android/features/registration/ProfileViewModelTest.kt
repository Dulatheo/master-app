package kz.masterapp.android.features.registration

import android.app.Application
import android.content.Context
import androidx.test.core.app.ApplicationProvider
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.support.FakeNewAppointmentRepository
import kz.masterapp.android.support.FakeProfileRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/**
 * The ViewModel over the real store and fakes: which banner or notice a save shows, where it goes, and that
 * the route follows the editor policy the store remembers rather than the arguments of the call that
 * finishes the save. Request order and the sign-out races are pinned in `ProfileBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ProfileViewModelTest {
    private val requests = FakeRequestCoordinator()
    private val repository = FakeProfileRepository()
    private val router = AppRouter()
    private val place = Workplace(city = "Алматы", address = "Абая 1")
    private val impact = AddressImpact(newId(), "c1", "Client", startAt(today().plusDays(1), 600))
    private var workspace: Workspace? = Workspace(Master("m", "+77000000001", true, Profile(firstName = "Aigerim")))
    private lateinit var flow: RegistrationFlow
    private lateinit var newAppointment: NewAppointmentStore
    private lateinit var store: ProfileStore
    private lateinit var vm: ProfileViewModel

    @Before fun setup() {
        val prefs = ApplicationProvider.getApplicationContext<Application>().getSharedPreferences("preferences", Context.MODE_PRIVATE)
        flow = RegistrationFlow(prefs)
        newAppointment = NewAppointmentStore(requests, FakeNewAppointmentRepository()) { workspace?.master?.profile }
        store = ProfileStore(requests, repository, { workspace?.master?.profile },
            { transform -> workspace = workspace?.let { it.copy(master = transform(it.master)) } }, { "" }, { })
        vm = ProfileViewModel(store, flow, router, requests, newAppointment) { workspace }
    }

    private fun editWorkplace() {
        vm.openProfile(2)
        vm.update { it.copy(workplaces = listOf(place), defaultWorkplaceId = place.id) }
    }

    @Test fun openProfileStartsEditingTheSavedProfileAtTheStep() {
        vm.update { it.copy(firstName = "Draft") }
        vm.openProfile(3)
        assertEquals(workspace!!.master.profile, vm.draft)
        assertEquals(3, vm.step)
        assertEquals("profile", router.route)
    }

    @Test fun theFirstSaveFinishesRegistrationWithoutABannerOrANotice() {
        workspace = Workspace(Master("m", "+77000000001", false))
        vm.set(Profile(firstName = "Aigerim"))
        vm.save()
        assertEquals("welcome", router.route)
        assertTrue(requests.banners.isEmpty())
        assertTrue(requests.notices.isEmpty())
        assertEquals(1, requests.reloads)
        assertFalse(vm.registering)
    }

    @Test fun anEditLeavesTheEditorAndShowsTheSavedNotice() {
        vm.openProfile()
        vm.save()
        assertEquals("main", router.route)
        assertEquals(listOf("android.saved"), requests.notices)
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun editingHoursShowsTheHoursBannerInsteadOfTheNotice() {
        vm.openProfile(3)
        vm.save()
        assertEquals(listOf("banner.hoursUpdated"), requests.banners)
        assertTrue(requests.notices.isEmpty())
    }

    @Test fun changingWorkplacesShowsTheAddressBanner() {
        editWorkplace()
        vm.save()
        assertEquals(listOf("banner.addressAdded"), requests.banners)
        assertTrue(requests.notices.isEmpty())
        assertEquals("main", router.route)
    }

    @Test fun aConfirmedSaveStaysInTheEditorBecauseTheStoreRemembersThePolicy() {
        repository.affected = listOf(impact)
        editWorkplace()
        vm.save(stayInEditor = true)
        assertEquals("profile", router.route)
        assertNotNull(vm.pendingAddressChange)
        // The confirmation passes the default arguments: the route follows the remembered policy.
        vm.save(vm.pendingAddressChange!!.second.token)
        assertEquals("profile", router.route)
        assertEquals(listOf("banner.addressAdded"), requests.banners)
        assertNull(vm.pendingAddressChange)
    }

    @Test fun aConfirmedSaveThatDidNotAskToStayLeavesTheEditor() {
        repository.affected = listOf(impact)
        editWorkplace()
        vm.save()
        vm.save(vm.pendingAddressChange!!.second.token)
        assertEquals("main", router.route)
    }

    @Test fun savingServicesShowsTheBannerBeforeTheCallback() {
        vm.openProfile(1)
        val order = mutableListOf<String>()
        vm.saveServices(listOf(Service(id = "s1", name = "Cut"))) { order.add("callback:${requests.banners}") }
        assertEquals(listOf("callback:[banner.serviceAdded]"), order)
        assertEquals(listOf("save"), repository.calls)
    }

    @Test fun theFirstBookingOpensAFreshDraftThenTheForm() {
        newAppointment.open(Client(id = "c"), "2031-03-03", "10:00", listOf(Service(id = "s")))
        vm.startFirstBooking()
        assertNull(newAppointment.draft.client)
        assertEquals(today().toString(), newAppointment.draft.day)
        assertTrue(newAppointment.draft.services.isEmpty())
        assertEquals("booking", router.route)
    }

    @Test fun leavingGoesBackToTheMainRoute() {
        vm.openProfile()
        vm.leave()
        assertEquals("main", router.route)
    }

    @Test fun theStepIsTheRegistrationFlowsStep() {
        vm.step = 2
        assertEquals(2, flow.step)
        flow.step = 3
        assertEquals(3, vm.step)
    }
}
