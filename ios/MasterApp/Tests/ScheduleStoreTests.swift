import Combine
import Foundation

/// Host-side checks of ScheduleStore and BreaksStore in the mock session: closed days, the timeline's
/// range, the regular breaks, revealing a new block, sign-out, and redraws of the screens that
/// observe the store. Requests through the real BackendClient are pinned in BackendTransportTests.
@main
struct ScheduleStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() {
        let calendar = BookingCalendar.calendar
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func at(_ day: Date, _ minute: Int) -> Date { BookingCalendar.date(on: day, minute: minute)! }

        let state = AppDependencies()
        state.profile.draft.selectedWeekdays = Set(0...6)
        let schedule = state.scheduleStore
        let newAppointment = state.newAppointmentStore
        let breaks = state.breaksStore
        let client = ClientMocks.all[0]
        let service = [BookingService(name: "Test service", minutes: 30, price: 1000)]

        check(!schedule.isRemote && schedule.markedDays.isEmpty && !schedule.hasLoadedDay(today), "The mock session is local and has loaded nothing")

        // A closed day hides the sample events and offers no times; reopening brings the entries back.
        check(!schedule.scheduleEntries(on: today).isEmpty && !schedule.todayAppointments.isEmpty, "The sample events are on today")
        schedule.setDayClosed(today, closed: true)
        check(schedule.isDayClosed(today) && schedule.scheduleEntries(on: today).isEmpty && schedule.todayAppointments.isEmpty, "A closed day hides its entries")
        check(schedule.availableStarts(on: today, minutes: 30, now: today).isEmpty, "A closed day offers no times")
        check(schedule.timelineRange(on: today) == nil, "The mock session shows no timeline for a closed day")
        schedule.setDayClosed(today, closed: false)
        check(!schedule.scheduleEntries(on: today).isEmpty, "Reopening brings the entries back")

        // The timeline range follows the working hours in the mock session.
        check(schedule.timelineRange(on: tomorrow) == 600..<1200, "The range is the working hours")
        check(schedule.bookingHours.range(on: tomorrow) == 600..<1200, "The booking hours are the working hours")
        state.profile.draft.selectedWeekdays = []
        check(schedule.timelineRange(on: tomorrow) == nil, "A day off has no range")
        state.profile.draft.selectedWeekdays = Set(0...6)

        // Regular breaks: the classic lunch, or the gaps between the day's intervals.
        check(schedule.regularBreaks(on: tomorrow) == [840..<900], "The lunch break is a regular break")
        let weekday = (calendar.component(.weekday, from: tomorrow) + 5) % 7
        let place = UUID()
        state.profile.draft.workIntervals = [
            WorkInterval(weekday: weekday, start: 600, end: 720, workplaceId: place),
            WorkInterval(weekday: weekday, start: 780, end: 840, workplaceId: place),
            WorkInterval(weekday: weekday, start: 840, end: 900, workplaceId: place),
        ]
        check(schedule.regularBreaks(on: tomorrow) == [720..<780], "The gaps between intervals are regular breaks")
        state.profile.draft.workIntervals = nil

        // A break takes the time it is added on, and cancelling is not its business.
        let breakStart = at(tomorrow, 660)
        check(schedule.addBreak(start: breakStart, minutes: 30) && breaks.breaks.count == 1, "A break is added on a free time")
        check(!schedule.addBreak(start: breakStart, minutes: 30), "A break is refused on a taken time")
        check(schedule.scheduleEntries(on: tomorrow).contains { $0.isBreak && $0.id == breaks.breaks[0].id }, "The break is on the day's entries")
        check(breaks.intervals(excludingChildrenOf: UUID()).count == 1, "A break without a parent is always counted")

        // A new block: off Home the Schedule jumps to its day, on Home it stays where it is.
        check(newAppointment.createBookings(client: client, services: service, starts: [at(tomorrow, 720)], note: "", remindClient: false), "A booking is created")
        let created = state.bookingsStore.bookings.last!
        schedule.scheduleDate = today
        schedule.revealCreatedAppointment(created.id)
        check(schedule.scheduleDate == created.start && schedule.timelineHighlight == created.id, "Off Home the Schedule jumps to the new block and lights it")
        schedule.timelineHighlight = nil
        state.router.go(to: .home)
        schedule.scheduleDate = today
        schedule.revealCreatedAppointment(created.id)
        check(schedule.scheduleDate == today && schedule.timelineHighlight == created.id, "On Home the Schedule stays and the block is lit")
        schedule.timelineHighlight = nil
        schedule.revealCreatedAppointment(UUID())
        check(schedule.timelineHighlight == nil, "An unknown block is not lit")

        // Sign-out resets the schedule and the sheet's request, but not the draft, the highlight or the sheet's last choice.
        let model = state.scheduleViewModel
        model.timelineDraft = TimelineDraft(day: tomorrow, start: 600, minutes: 60)
        model.timelineQuickCreate = true
        let lit = UUID()
        schedule.timelineHighlight = lit
        check(newAppointment.createBookings(client: client, services: service, starts: [at(tomorrow, 960)], note: "", remindClient: false, bufferMinutes: 15),
              "A booking with a break after it is created")
        check(newAppointment.appointmentNotice != nil && newAppointment.createdAppointmentToReveal != nil, "A booking sets the banner and the block to reveal")
        check(breaks.breaks.count == 2, "The break after the booking joins the breaks")
        schedule.setDayClosed(tomorrow, closed: true)
        newAppointment.open(client: client, date: tomorrow, start: at(tomorrow, 900), services: service)
        check(newAppointment.isPresented && newAppointment.client?.id == client.id, "The sheet is open for the client")
        state.session.logOut()
        check(breaks.breaks.isEmpty && !schedule.isDayClosed(tomorrow) && schedule.markedDays.isEmpty, "Sign-out empties the breaks, closed days and marks")
        check(calendar.isDateInToday(schedule.scheduleDate), "Sign-out returns the Schedule to today")
        check(!newAppointment.isPresented && newAppointment.client == nil && newAppointment.appointmentNotice == nil
              && newAppointment.createdAppointmentToReveal == nil, "Sign-out closes the sheet and forgets the client and the banner")
        check(newAppointment.date == tomorrow && newAppointment.start == at(tomorrow, 900) && newAppointment.services == service,
              "Sign-out leaves the sheet's last date, time and services")
        check(model.timelineDraft != nil && model.timelineQuickCreate && schedule.timelineHighlight == lit,
              "Sign-out leaves the timeline draft, the quick-create flag and the highlight")

        // The screens that observe the schedule store redraw when it, the breaks or the profile change.
        var redraws = 0
        let sink = schedule.objectWillChange.sink { redraws += 1 }
        schedule.scheduleDate = today
        check(redraws > 0, "A schedule change redraws the schedule store's observers")
        redraws = 0
        breaks.add(ScheduleBreak(start: at(tomorrow, 660), minutes: 15))
        check(redraws > 0, "A breaks change redraws the schedule store's observers")
        redraws = 0
        state.profile.draft.workIntervals = nil
        check(redraws > 0, "A profile change redraws the schedule store's observers")
        sink.cancel()
        print("Schedule store: closed days, range, regular breaks, reveal, sign-out and redraws passed")
    }
}
