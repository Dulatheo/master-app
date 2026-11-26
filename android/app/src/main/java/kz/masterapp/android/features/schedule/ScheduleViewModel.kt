package kz.masterapp.android.features.schedule

import androidx.compose.runtime.Composable
import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import kotlinx.coroutines.Job
import kz.masterapp.android.AppDependencies
import kz.masterapp.android.shared.BookingRequest
import kz.masterapp.android.shared.BookingsStore
import kz.masterapp.android.shared.BreaksStore
import kz.masterapp.android.shared.ClientsStore
import kz.masterapp.android.shared.NewAppointmentStore
import kz.masterapp.android.shared.RequestCoordinator
import kz.masterapp.android.shared.ScheduleStore
import kz.masterapp.android.shared.TimelineDraft
import kz.masterapp.android.shared.firstFreeTimelineStart
import kz.masterapp.android.shared.timelineConflicts
import kz.masterapp.core.*
import java.time.LocalDate

/**
 * Home's day list, the Schedule tab, the timeline and its quick-create sheet: the rows of a day, the
 * days' loading, closing and reopening a day, and creating a break or a booking from the timeline
 * with the dark banner that jumps to the new block. The rows are the shared list, in stored order.
 * [profile] is the master's profile from the session.
 */
class ScheduleViewModel(
    private val schedule: ScheduleStore,
    private val bookings: BookingsStore,
    private val breaks: BreaksStore,
    private val newAppointment: NewAppointmentStore,
    private val clientsStore: ClientsStore,
    private val requests: RequestCoordinator,
    private val profileOf: () -> Profile?,
) : ViewModel() {
    val busy: Boolean get() = requests.busy
    val profile: Profile? get() = profileOf()
    /** Bookings and breaks, in the order the server sent them. */
    val rows: List<Event> get() = bookings.events
    val markedDays: Set<String> get() = schedule.markedDays
    val dayLoadFailed: String? get() = schedule.dayLoadFailed
    val timelineHighlight: String? get() = schedule.timelineHighlight
    /** The quick-create sheet's state; null while it is closed. */
    val draft: TimelineDraft? get() = schedule.timelineDraft
    /** The day shown on the Schedule tab. */
    var scheduleDay: String
        get() = schedule.scheduleDay
        set(value) { schedule.scheduleDay = value }
    val clients: List<Client> get() = clientsStore.items

    /** Switching to the Schedule tab shows today. */
    fun resetScheduleDay() { schedule.scheduleDay = today().toString() }

    /** Starts a new booking draft for [day]; the caller then opens the form through the router. */
    fun startBooking(day: String) = newAppointment.open(null, day, null, emptyList())

    fun isClosed(day: String) = day in schedule.closedDays

    fun hasLoadedDay(day: String) = schedule.hasLoadedDay(day)

    /** The active, non-cancelled rows that start on [day], by start. */
    fun dayRows(day: String): List<Event> = bookings.events.filter { it.active && dayOf(it.start).toString() == day }.sortedBy { it.start }

    /** What Home lists for [day]: scheduled bookings and breaks, by start. */
    fun homeEvents(day: String): List<Event> =
        bookings.events.filter { dayOf(it.start).toString() == day && (it.kind == "break" || it.status == "scheduled") }.sortedBy { it.start }

    /** A booking or a break by id, for the details and for the highlighted block. */
    fun event(id: String): Event? = bookings.events.firstOrNull { it.id == id }

    // Loading

    fun selectDay(day: String): Job? = schedule.ensureDay(day)

    fun selectHomeDay(day: String) = schedule.selectHomeDay(day)

    /** The Schedule tab opened: the closed days are read. */
    fun appear() = schedule.loadClosedDays()

    fun loadClients(): Job? = clientsStore.load()

    // Days

    fun closeDay(day: String) = schedule.setDayClosed(day, true)

    fun reopenDay(day: String) = schedule.setDayClosed(day, false)

    // Timeline

    fun openDraft(day: String, start: Int) = schedule.openTimelineDraft(day, start)

    fun updateDraft(change: (TimelineDraft) -> TimelineDraft) = schedule.updateTimelineDraft(change)

    fun closeDraft() = schedule.closeTimelineDraft()

    /** The start the "+" button opens the sheet at, if the day has a free spot. */
    fun firstFreeStart(day: String): Int? = profileOf()?.let { firstFreeTimelineStart(bookings.events, it, day) }

    /** "Name 10:00–11:45" / "break 14:00–15:00" for what overlaps start..end. */
    fun conflicts(day: String, start: Int, end: Int, breakWord: String): List<String> =
        profileOf()?.let { timelineConflicts(bookings.events, it, day, start, end, breakWord) } ?: emptyList()

    /**
     * Saves the draft as a break or as a booking. On success the sheet closes and the dark banner with
     * [title] and [subtitle] shows; its action opens the day and highlights the new block.
     */
    fun createFromTimeline(asBreak: Boolean, title: String, subtitle: String) {
        val draft = schedule.timelineDraft ?: return
        if (!asBreak && !draft.isLongEnough) return
        val start = startAt(LocalDate.parse(draft.day), draft.start)
        val created = { id: String? ->
            schedule.closeTimelineDraft()
            requests.showBanner(title, subtitle, true) {
                schedule.scheduleDay = draft.day
                id?.let { schedule.highlightTimeline(it) }
            }
        }
        if (asBreak) breaks.create(start, draft.minutes, created)
        else newAppointment.create({
            val catalog = profileOf()?.services.orEmpty()
            val services = draft.serviceIds.mapNotNull { id -> catalog.find { it.id == id } }
            val booked = services.zip(TimelineDraft.lengths(services.map { it.minutes }, draft.minutes)) { service, minutes -> service.copy(minutes = minutes) }
            BookingRequest(draft.client!!, booked, listOf(start), "", false, listOf(profileOf()?.workplaceAt(start, draft.minutes)))
        }, created)
    }
}

@Composable fun scheduleViewModel(dependencies: AppDependencies): ScheduleViewModel =
    viewModel(factory = viewModelFactory {
        initializer {
            ScheduleViewModel(dependencies.schedule, dependencies.bookings, dependencies.breaks, dependencies.newAppointment, dependencies.clients,
                dependencies.session, dependencies.profile)
        }
    })
