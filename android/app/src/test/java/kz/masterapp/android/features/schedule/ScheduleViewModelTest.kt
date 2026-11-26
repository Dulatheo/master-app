package kz.masterapp.android.features.schedule

import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.BreaksStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.android.shared.TimelineDraft
import kz.masterapp.android.support.FakeBookingsRepository
import kz.masterapp.android.support.FakeClientsRepository
import kz.masterapp.android.support.FakeMarkedDaysCache
import kz.masterapp.android.support.FakeNewAppointmentRepository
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
 * The ViewModel and the stores over fakes: the rows of a day in stored order, loading, closing a day,
 * and the timeline's create with its dark banner. Request order, the reload and the sign-out races
 * are pinned in `ScheduleBehaviorTest`.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ScheduleViewModelTest {
    private val monday = LocalDate.of(2031, 3, 3)
    private val day = monday.toString()
    private val service = Service(id = "s1", name = "Manicure", minutes = 45, priceMinor = 500_000)
    private val client = Client(id = "c1", name = "Anna", phone = "+77010000001")
    private val requests = FakeRequestCoordinator()
    private val scheduleRepository = FakeScheduleRepository()
    private val appointmentRepository = FakeNewAppointmentRepository()
    private val cache = FakeMarkedDaysCache()
    private var profile: Profile? = Profile(services = listOf(service))
    private lateinit var bookings: BookingsStore
    private lateinit var schedule: ScheduleStore
    private lateinit var appointment: NewAppointmentStore
    private lateinit var vm: ScheduleViewModel

    @Before fun setup() {
        bookings = BookingsStore(requests, FakeBookingsRepository()) { _, _ -> }
        schedule = ScheduleStore(requests, scheduleRepository, bookings, { profile }, cache)
        val breaks = BreaksStore(requests, scheduleRepository, bookings)
        val newAppointment = NewAppointmentStore(requests, appointmentRepository) { profile }
        appointment = newAppointment
        vm = ScheduleViewModel(schedule, bookings, breaks, newAppointment, ClientsStore(requests, FakeClientsRepository()), requests) { profile }
    }

    private fun row(id: String, kind: String, from: Int, to: Int, name: String = "") =
        Event(id, kind, clientName = name, start = startAt(monday, from), end = startAt(monday, to))

    private fun home(vararg events: Event, closed: Boolean = false) =
        schedule.applyHome(HomePage(Master("m", "+77000000001", true, profile ?: Profile()), events.toList(), closed, day))

    @Test fun startBookingOpensAnEmptyDraftForTheDay() {
        vm.startBooking(day)
        assertEquals(day, appointment.draft.day)
        assertNull(appointment.draft.client)
        assertNull(appointment.draft.start)
        assertTrue(appointment.draft.services.isEmpty())
    }

    @Test fun resetScheduleDayShowsToday() {
        vm.scheduleDay = day
        vm.resetScheduleDay()
        assertEquals(today().toString(), vm.scheduleDay)
    }

    @Test fun rowsKeepTheOrderOfTheAnswerAndHomeSortsByStart() {
        home(row("a", "booking", 660, 720, "Anna"), row("b", "break", 600, 630), row("c", "booking", 630, 675, "Bela"))
        assertEquals(listOf("a", "b", "c"), vm.rows.map { it.id })
        assertEquals(listOf("b", "c", "a"), vm.homeEvents(day).map { it.id })
        assertEquals(listOf("b", "c", "a"), vm.dayRows(day).map { it.id })
    }

    @Test fun conflictsListTheRowsInStoredOrder() {
        home(row("a", "booking", 660, 720, "Anna"), row("b", "break", 600, 630), row("c", "booking", 630, 675, "Bela"))
        assertEquals(listOf("Anna 11:00–12:00", "break 10:00–10:30", "Bela 10:30–11:15"), vm.conflicts(day, 600, 720, "break"))
        profile = null
        assertTrue(vm.conflicts(day, 600, 720, "break").isEmpty())
    }

    @Test fun eventFindsABreakAndABooking() {
        home(row("a", "booking", 660, 720, "Anna"), row("b", "break", 600, 630))
        assertEquals("break", vm.event("b")?.kind)
        assertEquals("booking", vm.event("a")?.kind)
        assertNull(vm.event("missing"))
    }

    @Test fun theFirstFreeStartIsTheNextFreeHourFromNoon() {
        assertEquals(720, vm.firstFreeStart(day))
        home(row("a", "booking", 720, 780, "Anna"))
        assertEquals(840, vm.firstFreeStart(day))
    }

    @Test fun aDayLoadsOnlyAfterHomeAndHomeAnswersMarkTheDayClosed() {
        scheduleRepository.days = mapOf(day to DayPage(day, listOf(row("a", "booking", 660, 720, "Anna")), closed = true))
        vm.selectDay(day)
        assertFalse(vm.hasLoadedDay(day))
        assertTrue(vm.rows.isEmpty())
        home()
        vm.selectDay(day)
        assertTrue(vm.hasLoadedDay(day))
        assertTrue(vm.isClosed(day))
        assertEquals(listOf("a"), vm.rows.map { it.id })
    }

    @Test fun aFailedDayIsRememberedAndReported() {
        home()
        scheduleRepository.fails = true
        // Home already loaded its own day, so another day is used.
        val other = monday.plusDays(1).toString()
        vm.selectDay(other)
        assertEquals(other, vm.dayLoadFailed)
        assertFalse(vm.hasLoadedDay(other))
        assertEquals(1, requests.reported.size)
    }

    @Test fun closeAndReopenSendTheRequestWithoutABanner() {
        vm.closeDay(day)
        vm.reopenDay(day)
        assertEquals(listOf("close:$day:true", "close:$day:false"), scheduleRepository.calls)
        assertTrue(requests.banners.isEmpty())
    }

    @Test fun closingIsIgnoredWhileBusy() {
        requests.busy = true
        vm.closeDay(day)
        assertTrue(scheduleRepository.calls.isEmpty())
    }

    @Test fun aTimelineBreakIsSavedThenTheSheetClosesAndTheDarkBannerJumpsToIt() {
        vm.openDraft(day, 600)
        assertEquals(60, vm.draft?.minutes)
        vm.createFromTimeline(true, "banner.breakAdded", "Mon, 10:00 – 11:00")
        assertEquals(listOf("break:${startAt(monday, 600)}:60"), scheduleRepository.calls)
        assertNull(vm.draft)
        val banner = requests.shown.single()
        assertEquals("banner.breakAdded", banner.key)
        assertEquals("Mon, 10:00 – 11:00", banner.subtitle)
        assertTrue(banner.dark)
        vm.scheduleDay = LocalDate.of(2031, 3, 4).toString()
        banner.action!!()
        assertEquals(day, vm.scheduleDay)
        assertEquals("break-1", vm.timelineHighlight)
    }

    @Test fun aTimelineBookingSendsTheClientWithItsIdAndTheDraftsDuration() {
        vm.openDraft(day, 600)
        vm.updateDraft { it.copy(client = client, clientIsNew = true, serviceIds = listOf(service.id)) }
        vm.createFromTimeline(false, "banner.appointmentAdded", "Anna · Manicure")
        val created = appointmentRepository.created.single()
        assertEquals(client, created.client)
        assertEquals(listOf(service.copy(minutes = 60)), created.services)
        assertEquals(listOf(startAt(monday, 600)), created.starts)
        assertEquals("", created.note)
        assertFalse(created.remindClient)
        assertEquals(0, created.bufferMinutes)
        assertNull(created.discount)
        assertNull(vm.draft)
        assertTrue(requests.shown.single().dark)
        requests.shown.single().action!!()
        assertEquals("booking-1", vm.timelineHighlight)
    }

    @Test fun aTimelineBookingSendsSeveralServicesInThePickedOrder() {
        val color = Service(id = "s2", name = "Color", minutes = 30, priceMinor = 300_000)
        profile = Profile(services = listOf(service, color))
        vm.openDraft(day, 600)
        vm.updateDraft { it.copy(client = client, serviceIds = listOf(color.id, service.id), minutes = 90) }
        vm.createFromTimeline(false, "banner.appointmentAdded", "Anna · Color, Manicure")
        // The last service absorbs the 15 minutes the master added to the duration.
        assertEquals(listOf(color, service.copy(minutes = 60)), appointmentRepository.created.single().services)
        assertNull(vm.draft)
    }

    @Test fun aVisitShorterThanFiveMinutesPerServiceIsNotSaved() {
        val ids = listOf("a", "b", "c", "d")
        profile = Profile(services = ids.map { Service(id = it, name = it, minutes = 15) })
        vm.openDraft(day, 600)
        vm.updateDraft { it.copy(client = client, serviceIds = ids, minutes = 15) }
        assertEquals(20, vm.draft!!.minimumMinutes)
        vm.createFromTimeline(false, "banner.appointmentAdded", "")
        assertTrue(appointmentRepository.created.isEmpty())
        assertNotNull(vm.draft)
    }

    @Test fun serviceLengthsAddUpToTheVisit() {
        assertEquals(listOf(60, 30), TimelineDraft.lengths(listOf(60, 30), 90))
        assertEquals(listOf(60, 60), TimelineDraft.lengths(listOf(60, 30), 120))
        assertEquals(listOf(40, 5), TimelineDraft.lengths(listOf(60, 30), 45))
        assertEquals(emptyList<Int>(), TimelineDraft.lengths(emptyList(), 60))
    }

    @Test fun aTimelineCreateIsIgnoredWhileBusyAndAFailureKeepsTheSheet() {
        vm.openDraft(day, 600)
        requests.busy = true
        vm.createFromTimeline(true, "banner.breakAdded", "")
        assertTrue(scheduleRepository.calls.isEmpty())
        requests.busy = false
        scheduleRepository.fails = true
        vm.createFromTimeline(true, "banner.breakAdded", "")
        assertNotNull(vm.draft)
        assertTrue(requests.shown.isEmpty())
        assertEquals(1, requests.reported.size)
    }

    @Test fun theDraftIsTrimmedToClosingTime() {
        vm.openDraft(day, 1050)
        assertEquals(30, vm.draft?.minutes)
        vm.closeDraft()
        assertNull(vm.draft)
    }
}
