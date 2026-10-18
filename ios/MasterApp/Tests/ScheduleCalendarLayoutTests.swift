import Foundation

@main
struct ScheduleCalendarLayoutTests {
    static func main() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
            calendar.date(from: DateComponents(year: year, month: month, day: day))!
        }
        let leap = ScheduleCalendarLayout.monthCells(date(2028, 2, 1), calendar: calendar)
        assert(leap.compactMap { $0 }.count == 29)
        assert(leap.count.isMultiple(of: 7))
        let sixRows = ScheduleCalendarLayout.monthCells(date(2026, 3, 1), calendar: calendar)
        assert(sixRows.count == 42 && sixRows.prefix(6).allSatisfy { $0 == nil })
        let week = ScheduleCalendarLayout.week(containing: date(2027, 1, 1), calendar: calendar)
        assert(week.first == date(2026, 12, 28) && week.last == date(2027, 1, 3))
        assert(Set(week).count == 7)

        typealias Item = ScheduleCalendarLayout.Item
        let a = Item(id: UUID(), start: 600, duration: 60)
        let b = Item(id: UUID(), start: 630, duration: 60)
        let c = Item(id: UUID(), start: 660, duration: 60)
        let d = Item(id: UUID(), start: 720, duration: 30)
        let positions = ScheduleCalendarLayout.placements([d, c, b, a])
        assert(positions.count == 4)
        let lookup = Dictionary(uniqueKeysWithValues: positions.map { ($0.id, $0) })
        assert(lookup[a.id]!.columns == 2 && lookup[b.id]!.columns == 2 && lookup[c.id]!.columns == 2)
        assert(lookup[a.id]!.column == lookup[c.id]!.column, "Back-to-back entries share a column")
        assert(lookup[a.id]!.column != lookup[b.id]!.column)
        assert(lookup[d.id]!.columns == 1, "A new overlap group uses the full width")
        let atMidnight = Item(id: UUID(), start: 1430, duration: 60)
        assert(atMidnight.end == 1440)
        assert(ScheduleCalendarLayout.placements([]).isEmpty)
        let sameStart = (0..<3).map { _ in Item(id: UUID(), start: 500, duration: 45) }
        let simultaneous = ScheduleCalendarLayout.placements(sameStart)
        assert(simultaneous.allSatisfy { $0.columns == 3 })
        assert(Set(simultaneous.map(\.column)).count == 3)
        assert(BookingCalendar.durationMinutes("1 ч 30 мин") == 90)
        assert(BookingCalendar.durationMinutes("1 сағ 30 мин") == 90)
        assert(BookingCalendar.durationMinutes("45 min") == 45)
        let hours = BookingHours(weekdays: [0, 1, 2, 3, 4], start: 570, end: 1050, breakStart: 780, breakEnd: 840)
        let monday = date(2026, 9, 14)
        assert(hours.range(on: monday, calendar: calendar) == 570..<1050)
        assert(hours.range(on: date(2026, 9, 13), calendar: calendar) == nil)
        var invalidHours = hours
        invalidHours.end = invalidHours.start
        assert(invalidHours.range(on: monday, calendar: calendar) == nil)
        let clickedTime = BookingCalendar.date(on: monday, minute: 615, calendar: calendar)!
        let slots = BookingCalendar.availableStarts(on: monday, minutes: 30, hours: hours,
                                                   busy: [], now: date(2026, 1, 1), calendar: calendar)
        assert(slots.contains(clickedTime), "Timeline time must be accepted unchanged by the booking form")
        assert(slots.first == BookingCalendar.date(on: monday, minute: 570, calendar: calendar))
        assert(slots.last == BookingCalendar.date(on: monday, minute: 1020, calendar: calendar))
        let busySlots = BookingCalendar.availableStarts(on: monday, minutes: 30, hours: hours,
            busy: [DateInterval(start: clickedTime, duration: 1800)], now: date(2026, 1, 1), calendar: calendar)
        assert(!busySlots.contains(clickedTime), "A prefilled time cannot bypass overlap validation")
        for sourceBottom: CGFloat in [120, 380, 650] {
            for progress: CGFloat in [0, 0.25, 0.5, 0.75, 1] {
                let transition = ScheduleCalendarLayout.Transition(
                    sourceRowBottom: sourceBottom, viewportHeight: 700, progress: progress)
                assert(abs(sourceBottom + transition.monthOffset - transition.rowBottom) < 0.001)
                assert(abs(76 + transition.timelineOffset - transition.rowBottom) < 0.001,
                       "Appointments must emerge directly below the moving calendar row")
                assert(transition.rowBottom + transition.revealedHeight <= 700.001)
                if progress == 0 { assert(transition.monthOffset == 0 && transition.revealedHeight == 0) }
                if progress == 1 { assert(transition.rowBottom == 76 && transition.revealedHeight == 624) }
            }
        }
        assert(ScheduleCalendarLayout.dayPageDirection(translation: -100, velocity: 0, width: 300) == 1)
        assert(ScheduleCalendarLayout.dayPageDirection(translation: 100, velocity: 0, width: 300) == -1)
        assert(ScheduleCalendarLayout.dayPageDirection(translation: -10, velocity: 0, width: 300) == 0)
        assert(ScheduleCalendarLayout.dayPageDirection(translation: -10, velocity: -2000, width: 300) == 1)
        assert(ScheduleCalendarLayout.dayPageDirection(translation: 0, velocity: 0, width: 0) == 0)
        print("Schedule calendar: grids, overlaps, working hours, slot times and transitions passed")
    }
}
