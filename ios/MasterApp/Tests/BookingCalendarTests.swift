import Foundation

/// Run with BookingModels.swift using swiftc; no simulator or disk-backed store needed.
@main
struct BookingCalendarTests {
    static func main() {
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
        print("BookingCalendar: availability, boundaries, dates, and multi-service totals passed")
    }
}
