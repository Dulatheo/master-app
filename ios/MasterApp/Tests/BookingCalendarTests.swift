import Foundation

/// Run with BookingModels.swift using swiftc; no simulator or disk-backed store needed.
@main
struct BookingCalendarTests {
    static func main() {
        let legacyService = BookingService(id: UUID(uuidString: "aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa")!, name: "Hair", minutes: 30, price: 5000)
        assert(legacyService.resolvedColor == "#7C3AED")
        var coloredService = legacyService
        coloredService.color = "#BE185D"
        let payload = BackendService(coloredService)
        let decoded = try! JSONDecoder().decode(BackendService.self, from: JSONEncoder().encode(payload))
        assert(decoded.bookingService.resolvedColor == "#BE185D")
        assert(decoded.catalogService.resolvedColor == "#BE185D")

        // Price fields: grouped while typing, digits only; a typed 0 stays only where it is allowed.
        assert(PriceInput.grouped("12500") == "12 500")
        assert(PriceInput.grouped("1a2 5,00") == "12 500")
        assert(PriceInput.grouped("007000") == "7 000")
        assert(PriceInput.grouped("0") == "" && PriceInput.grouped("00", allowsZero: true) == "0" && PriceInput.grouped("", allowsZero: true) == "")
        assert(PriceInput.grouped("1234567890") == "123 456 789" && PriceInput.grouped("123456789", maxDigits: 8) == "12 345 678")
        assert(PriceInput.tenge("12 500") == 12_500 && PriceInput.tenge("") == nil)

        // A completed visit's amount set by the master replaces services minus the discount.
        var visit = Booking(clientName: "A", clientPhone: "", start: Date(), services: [legacyService], note: "", remindClient: false)
        visit.discount = BookingDiscount(kind: "amount", value: 100_000, source: "custom", amountMinor: 100_000)
        assert(visit.calculatedPrice == 4000 && visit.price == 4000)
        visit.finalAmount = 3500
        assert(visit.price == 3500 && visit.calculatedPrice == 4000)
        visit.finalAmount = 0
        assert(visit.price == 0)

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10))!
        func at(_ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let hours = BookingHours(weekdays: [0, 1, 2, 3, 4], start: 600, end: 1200, breakStart: 840, breakEnd: 900)
        let busy = [DateInterval(start: at(10), end: at(11, 30))]
        let starts = BookingCalendar.availableStarts(on: day, minutes: 90, hours: hours, busy: busy, now: at(9), calendar: calendar)
        assert(starts.contains(at(11, 30)), "A visit can start exactly when the previous one ends")
        assert(!starts.contains(at(11)), "A visit cannot overlap another appointment")
        assert(starts.contains(at(12, 30)), "A visit may end exactly at the break")
        assert(!starts.contains(at(12, 45)), "The whole service must fit before a break")
        assert(!starts.contains(at(14)), "No booking may start in a break")
        assert(starts.contains(at(15)), "A visit may start when a break ends")
        assert(starts.last == at(18, 30), "The last 90-minute visit ends at closing time")

        let now = at(16, 7)
        let remaining = BookingCalendar.availableStarts(on: day, minutes: 45, hours: hours, busy: [], now: now, calendar: calendar)
        assert(remaining.first == at(16, 15), "Do not offer elapsed times today")
        assert(BookingCalendar.availableStarts(on: day, minutes: 0, hours: hours, busy: [], now: day, calendar: calendar).isEmpty)
        assert(BookingCalendar.availableStarts(on: day, minutes: 660, hours: hours, busy: [], now: day, calendar: calendar).isEmpty)
        let saturday = calendar.date(byAdding: .day, value: 2, to: day)!
        assert(BookingCalendar.availableStarts(on: saturday, minutes: 45, hours: hours, busy: [], now: day, calendar: calendar).isEmpty,
               "Days off must not offer slots")

        let laterDay = calendar.date(byAdding: .day, value: 1, to: day)!
        let laterStarts = BookingCalendar.availableStarts(on: laterDay, minutes: 90, hours: hours, busy: busy, now: day, calendar: calendar)
        assert(calendar.component(.hour, from: laterStarts.first!) == 10, "Today's bookings must not block another day")
        assert(BookingCalendar.durationMinutes("1 h 30 min") == 90)
        assert(BookingCalendar.durationMinutes("45 min") == 45)
        let services = [BookingService(name: "Manicure", minutes: 45, price: 7000),
                        BookingService(name: "Removal", minutes: 30, price: 2000)]
        let booking = Booking(clientName: "Test", clientPhone: "1234567", start: at(15), services: services,
                              note: "Gentle file", remindClient: false)
        assert(booking.minutes == 75 && booking.price == 9000 && booking.end == at(16, 15))
        let addedBreak = ScheduleBreak(start: at(16), minutes: 30)
        assert(addedBreak.interval.end == at(16, 30))
        let withBreak = BookingCalendar.availableStarts(on: day, minutes: 45, hours: hours,
                                                        busy: [addedBreak.interval], now: at(9), calendar: calendar)
        assert(!withBreak.contains(at(15, 30)), "A visit must not run into an added break")
        assert(!withBreak.contains(at(16)), "An added break blocks new visits")
        assert(withBreak.contains(at(16, 30)), "A visit can start at the break's end")
        var draft = RegistrationDraft()
        let addressA = UUID(), addressB = UUID()
        draft.selectedWeekdays = [0, 1]
        let exception = WorkInterval(weekday: 0, date: "2030-01-07", start: 600, end: 720, workplaceId: addressB)
        draft.workIntervals = [exception]
        draft.updateWeeklyIntervals(addresses: [0: addressA, 1: addressA])
        let monday = draft.workIntervals!.filter { $0.date == nil && $0.weekday == 0 }
        assert(monday.map(\.start) == [600, 900] && monday.map(\.end) == [840, 1200], "Shared hours preserve the regular break")
        let tuesday = draft.workIntervals!.filter { $0.date == nil && $0.weekday == 1 }
        draft.dayHours[0] = DayHours(start: RegistrationDraft.defaultTime(11, 0), end: RegistrationDraft.defaultTime(19, 0))
        draft.updateWeeklyIntervals(addresses: [0: addressB, 1: addressA], days: [0])
        assert(draft.workIntervals!.contains(exception), "Weekly edits preserve date exceptions")
        assert(draft.workIntervals!.filter { $0.date == nil && $0.weekday == 1 } == tuesday, "Editing one weekday leaves other intervals unchanged")
        let changedMonday = draft.workIntervals!.filter { $0.date == nil && $0.weekday == 0 }
        assert(changedMonday.allSatisfy { $0.workplaceId == addressB }, "Per-day address applies to both sides of the break")
        assert(changedMonday.first?.start == 660 && changedMonday.last?.end == 1140)
        draft.selectedWeekdays.remove(0)
        draft.updateWeeklyIntervals(addresses: [1: addressA], days: [0])
        assert(!draft.workIntervals!.contains { $0.date == nil && $0.weekday == 0 }, "Deselected weekdays stop accepting bookings")
        assert(draft.workIntervals!.contains(exception))
        print("BookingCalendar: availability, boundaries, dates, and multi-service totals passed")
    }
}
