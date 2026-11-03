package kz.masterapp.android.features.newappointment

import kotlinx.coroutines.runBlocking
import kz.masterapp.android.shared.AppRouter
import kz.masterapp.android.shared.BookingDraft
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ProfileStore
import kz.masterapp.android.shared.PromotionsStore
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.android.support.FakeBookingsRepository
import kz.masterapp.android.support.FakeClientsRepository
import kz.masterapp.android.support.FakeMarkedDaysCache
import kz.masterapp.android.support.FakeNewAppointmentRepository
import kz.masterapp.android.support.FakeProfileRepository
import kz.masterapp.android.support.FakePromotionsRepository
import kz.masterapp.android.support.FakeRequestCoordinator
import kz.masterapp.android.support.FakeScheduleRepository
import kz.masterapp.core.*
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.time.LocalDate

/**
 * The ViewModel and the store over fakes: the draft, the free slots, what a save sends and what
 * follows it, adding a service and discarding. Request order and the reload are pinned in
 * `ScreenTest` and `ScheduleBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class NewAppointmentViewModelTest {
    private val monday = LocalDate.of(2031, 3, 3)
    private val day = monday.toString()
    private val manicure = Service(id = "s1", name = "Manicure", minutes = 45, priceMinor = 500_000)
    private val pedicure = Service(id = "s2", name = "Pedicure", minutes = 60, priceMinor = 700_000)
    private val anna = Client(id = "c1", name = "Anna", phone = "+77010000001")
    private val requests = FakeRequestCoordinator()
    private val repository = FakeNewAppointmentRepository()
    private var profile = Profile(services = listOf(manicure))
    private val profileRepository = FakeProfileRepository()
    private val router = AppRouter()
    /** The catalogs the form saved, read from the profile repository. */
    private val savedServices get() = profileRepository.saved.map { it.first.services }
    /** 1 once the form went back to the main route, 0 while it is still open. */
    private val finished get() = if (router.route == "main") 1 else 0
    private lateinit var store: NewAppointmentStore
    private lateinit var schedule: ScheduleStore
    private lateinit var vm: NewAppointmentViewModel

    @Before fun setup() {
        val bookings = BookingsStore(requests, FakeBookingsRepository()) { _, _ -> }
        schedule = ScheduleStore(requests, FakeScheduleRepository(), bookings, { profile }, FakeMarkedDaysCache())
        store = NewAppointmentStore(requests, repository) { profile }
        vm = NewAppointmentViewModel(store, schedule, PromotionsStore(requests, FakePromotionsRepository()),
            ClientsStore(requests, FakeClientsRepository()), requests, { profile },
            ProfileStore(requests, profileRepository, { profile }, { }, { "" }, { }), router)
        router.openBooking()
    }

    @Test fun openReplacesTheWholeDraft() {
        store.update { it.copy(note = "old", bufferMinutes = 15, remindClient = true) }
        store.open(anna, day, null, listOf(manicure))
        assertEquals(anna, vm.draft.client)
        assertEquals(day, vm.draft.day)
        assertEquals(listOf(manicure), vm.draft.services)
        assertIsDefault(vm.draft)
    }

    /** A new draft has a new client with its own id, so the drafts are compared field by field. */
    private fun assertIsDefault(draft: BookingDraft) {
        assertEquals("", draft.note)
        assertEquals(0, draft.bufferMinutes)
        assertFalse(draft.remindClient)
        assertFalse(draft.isNew)
        assertFalse(draft.discountTouched)
        assertNull(draft.discountChoice)
        assertNull(draft.start)
    }

    @Test fun repeatMatchesByIdThenByNameElseKeepsTheOldService() {
        profile = Profile(services = listOf(manicure.copy(minutes = 50, priceMinor = 600_000), pedicure.copy(id = "new-id", minutes = 75)))
        val old = Event("e", "booking", start = startAt(monday, 600), end = startAt(monday, 700),
            services = listOf(manicure, pedicure, Service(id = "gone", name = "Gone")))
        val repeated = store.repeatServices(old)
        assertEquals(50, repeated[0].minutes)
        assertEquals("new-id", repeated[1].id)
        assertEquals("gone", repeated[2].id)
    }

    @Test fun slotsComeFromTheRepositoryAndAMissingStartIsDropped() = runBlocking {
        repository.starts = listOf(startAt(monday, 600), startAt(monday, 615))
        store.update { it.copy(day = day, start = startAt(monday, 900)) }
        assertEquals(repository.starts, vm.loadSlots(day, 45, 10))
        assertEquals(listOf("availability:$day:45:10"), repository.calls)
        assertNull(vm.draft.start)
        store.update { it.copy(start = startAt(monday, 615)) }
        vm.loadSlots(day, 45, 10)
        assertEquals(startAt(monday, 615), vm.draft.start)
    }

    @Test fun aSlotFailureIsThrownForTheScreen() {
        repository.fails = true
        try {
            runBlocking { vm.loadSlots(day, 45, 0) }
            fail("the failure must reach the screen")
        } catch (e: ApiFailure) {
            assertEquals(500, e.status)
        }
        assertTrue(requests.reported.isEmpty())
    }

    @Test fun createSendsTheFormAndThenLeavesMarksTheDayShowsTheBannerAndResets() {
        val start = startAt(monday, 600)
        store.open(anna, day, start, listOf(manicure))
        store.update { it.copy(note = "Gel", remindClient = true, bufferMinutes = 15) }
        vm.create(anna, null)
        val created = repository.created.single()
        assertEquals(anna, created.client)
        assertEquals(listOf(manicure), created.services)
        assertEquals(listOf(start), created.starts)
        assertEquals("Gel", created.note)
        assertTrue(created.remindClient)
        assertEquals(15, created.bufferMinutes)
        assertNull(created.discount)
        assertEquals(listOf(profile.workplaceAt(start, 45)), created.expectedWorkplaces)
        assertEquals(1, finished)
        assertNull(vm.draft.client)
        assertTrue(vm.draft.services.isEmpty())
        assertIsDefault(vm.draft)
        val banner = requests.shown.single()
        assertEquals("banner.appointmentAdded", banner.key)
        assertNull(banner.subtitle)
        assertFalse(banner.dark)
        banner.action!!()
        assertEquals(day, schedule.scheduleDay)
        assertEquals("booking-1", schedule.timelineHighlight)
    }

    @Test fun aFailedCreateKeepsTheFormAndAnIgnoredOneSendsNothing() {
        store.open(anna, day, startAt(monday, 600), listOf(manicure))
        requests.busy = true
        vm.create(anna, null)
        assertTrue(repository.created.isEmpty())
        requests.busy = false
        repository.fails = true
        vm.create(anna, null)
        assertEquals(0, finished)
        assertEquals(listOf(manicure), vm.draft.services)
        assertTrue(requests.shown.isEmpty())
        assertEquals(1, requests.reported.size)
    }

    @Test fun addServiceSavesTheWholeCatalogThenAppendsAndClearsTheStart() {
        store.open(anna, day, startAt(monday, 600), listOf(manicure))
        var added = 0
        vm.addService(pedicure) { added++ }
        assertEquals(listOf(listOf(manicure, pedicure)), savedServices)
        assertEquals(listOf(manicure, pedicure), vm.draft.services)
        assertNull(vm.draft.start)
        assertEquals(1, added)
    }

    @Test fun addServiceDoesNotAppendPastTwentyServices() {
        store.open(anna, day, null, List(20) { Service(id = "s$it", name = "S$it") })
        var added = 0
        vm.addService(pedicure) { added++ }
        assertEquals(1, savedServices.size)
        assertEquals(20, vm.draft.services.size)
        assertEquals(0, added)
    }

    @Test fun discardResetsTheDraftAndLeaves() {
        store.open(anna, day, null, listOf(manicure))
        vm.discard()
        assertNull(vm.draft.client)
        assertTrue(vm.draft.services.isEmpty())
        assertEquals(1, finished)
    }
}
