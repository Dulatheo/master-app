import Foundation

/// Host-side checks of the local free-slot calculation: what the visit must avoid, what the break
/// after it must avoid (a shorter list), the work-interval stride, closed days, and the same rules
/// through the schedule store in the mock session.
@main
struct FreeSlotsTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() {
        let calendar = BookingCalendar.calendar
        let today = calendar.startOfDay(for: Date())
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        func at(_ day: Date, _ minute: Int) -> Date { BookingCalendar.date(on: day, minute: minute)! }
        func busy(_ day: Date, _ from: Int, _ to: Int) -> DateInterval { DateInterval(start: at(day, from), end: at(day, to)) }

        // 09:00-20:00, lunch 14:00-15:00, every weekday.
        let hours = BookingHours(weekdays: Set(0...6), start: 540, end: 1200, breakStart: 840, breakEnd: 900)
        func starts(_ minutes: Int, buffer: Int = 0, closed: Bool = false, intervals: [WorkInterval]? = nil,
                    visit: [DateInterval] = [], bufferBusy: [DateInterval] = []) -> [Date] {
            FreeSlots.starts(on: tomorrow, minutes: minutes, buffer: buffer, now: today, isClosed: closed, hours: hours,
                             intervals: intervals, visitBusy: visit, bufferBusy: bufferBusy)
        }

        // The visit avoids the visit list; the break after it does not look at that list.
        let sample = [busy(tomorrow, 600, 690)]
        check(!starts(30, visit: sample).contains(at(tomorrow, 585)), "A visit overlapping a sample event is refused")
        check(starts(30, visit: sample).contains(at(tomorrow, 570)), "A visit ending where a sample event starts is offered")
        check(starts(30, buffer: 15, visit: sample).contains(at(tomorrow, 570)), "A break overlapping a sample event is accepted")

        // The break after the visit avoids bookings and breaks.
        let booking = [busy(tomorrow, 600, 630)]
        check(starts(30, visit: booking, bufferBusy: booking).contains(at(tomorrow, 570)), "Without a buffer the visit before a booking is offered")
        check(!starts(30, buffer: 15, visit: booking, bufferBusy: booking).contains(at(tomorrow, 570)), "A break overlapping a booking or break is refused")
        check(starts(30, buffer: 15, visit: booking, bufferBusy: booking).contains(at(tomorrow, 540)), "A break that ends before the booking is accepted")

        // The break after the visit ignores working hours and the regular lunch break.
        check(starts(30).last == at(tomorrow, 1170), "The last start without a buffer is 19:30")
        check(starts(30, buffer: 15).last == at(tomorrow, 1170), "A break running past the closing time is accepted")
        check(starts(30, buffer: 30).contains(at(tomorrow, 810)), "A break running into the lunch break is accepted")
        check(!starts(30, buffer: 30).contains(at(tomorrow, 840)), "A visit inside the lunch break is refused")

        // Buffer 0 is the plain calculation.
        check(starts(45, buffer: 0, visit: sample) == starts(45, visit: sample), "No buffer filters nothing")

        // A closed day offers nothing.
        check(starts(30, closed: true).isEmpty && starts(30, buffer: 15, closed: true).isEmpty, "A closed day offers nothing")

        // Work intervals: a 15-minute stride inside each interval; the break may pass the interval's end.
        let place = UUID()
        let intervals = [WorkInterval(start: 600, end: 720, workplaceId: place), WorkInterval(start: 780, end: 840, workplaceId: place)]
        let plain = starts(60, intervals: intervals)
        check(plain == [600, 615, 630, 645, 660, 780].map { at(tomorrow, $0) }, "Starts follow a 15-minute stride inside each interval")
        check(starts(60, buffer: 15, intervals: intervals) == plain, "A break past an interval's end is accepted")
        check(starts(60, intervals: intervals, visit: [busy(tomorrow, 630, 660)]) == [660, 780].map { at(tomorrow, $0) }, "Busy time removes the overlapping starts of an interval")
        check(starts(0, intervals: intervals).isEmpty && starts(180, intervals: intervals).isEmpty, "A visit that does not fit any interval offers nothing")
        check(starts(60, intervals: []).isEmpty, "A day without intervals offers nothing")

        // The same rules in the mock session. The sample events of the mock session occupy today only.
        let state = AppState()
        state.registrationDraft.selectedWeekdays = Set(0...6)
        state.registrationDraft.workStart = RegistrationDraft.defaultTime(9, 0)
        let schedule = state.scheduleStore
        let todayStarts = schedule.availableStarts(on: today, minutes: 30, now: today)
        check(!todayStarts.contains(at(today, 600)) && !todayStarts.contains(at(today, 585)), "The visit avoids the sample appointment at 10:00")
        check(todayStarts.contains(at(today, 570)), "A visit before the sample appointment is offered")
        check(schedule.availableStarts(on: today, minutes: 30, buffer: 15, now: today).contains(at(today, 570)),
              "The break after the visit may overlap the sample appointment")
        check(schedule.availableStarts(on: tomorrow, minutes: 30, now: today).contains(at(tomorrow, 600)), "The sample events do not occupy other days")

        // A sample break (13:30-14:00, with its length spelled out) occupies the visit but not the break after it;
        // a real break at the same time refuses both.
        let sampleBreak = ScheduleEntry(time: "13:30", title: "Sample", subtitle: "30 мин", price: nil, isBreak: true, additionalInfo: nil)
        let sampleStore = ScheduleStore(repository: MockScheduleRepository(), requests: state.session, isRemote: false,
                                        bookings: state.bookingsStore, breaks: state.breaksStore, previewBreaks: [sampleBreak],
                                        profile: { state.registrationDraft }, isOnHome: { false })
        check(!sampleStore.availableStarts(on: today, minutes: 30, now: today).contains(at(today, 795)), "The visit avoids the sample break")
        check(sampleStore.availableStarts(on: today, minutes: 30, now: today).contains(at(today, 780)), "A visit ending where the sample break starts is offered")
        check(sampleStore.availableStarts(on: today, minutes: 30, buffer: 15, now: today).contains(at(today, 780)),
              "The break after the visit may overlap the sample break")
        state.breaksStore.add(ScheduleBreak(start: at(today, 810), minutes: 30))
        check(sampleStore.availableStarts(on: today, minutes: 30, now: today).contains(at(today, 780)), "A visit before a real break is offered")
        check(!sampleStore.availableStarts(on: today, minutes: 30, buffer: 15, now: today).contains(at(today, 780)),
              "The break after the visit may not overlap a real break")
        state.breaksStore.reset()

        // A booking is not a sample event: the break after the visit may not overlap it.
        let client = ClientMocks.all[0]
        let service = [BookingService(name: "Test service", minutes: 30, price: 1000)]
        check(state.newAppointmentStore.createBookings(client: client, services: service, starts: [at(tomorrow, 600)], note: "", remindClient: false), "A booking at 10:00 is created")
        check(schedule.availableStarts(on: tomorrow, minutes: 30, now: today).contains(at(tomorrow, 570)), "The visit before the booking is offered")
        check(!schedule.availableStarts(on: tomorrow, minutes: 30, buffer: 15, now: today).contains(at(tomorrow, 570)), "The break after the visit may not overlap the booking")

        // A closed day offers nothing.
        schedule.setDayClosed(tomorrow, closed: true)
        check(schedule.availableStarts(on: tomorrow, minutes: 30, now: today).isEmpty, "A closed day offers nothing in the store")
        print("Free slots: visit and break lists, hours, work intervals, closed days and sample events passed")
    }
}
