import Foundation

/// Calendar math and collision layout are independent of SwiftUI for testing.
enum ScheduleCalendarLayout {
    static let weekHeaderHeight: CGFloat = 76

    /// The month surface and the timeline share the same moving row boundary.
    struct Transition {
        let sourceRowBottom: CGFloat
        let viewportHeight: CGFloat
        let progress: CGFloat
        private var fraction: CGFloat { min(1, max(0, progress)) }
        var monthOffset: CGFloat { (weekHeaderHeight - sourceRowBottom) * fraction }
        var rowBottom: CGFloat { sourceRowBottom + monthOffset }
        var timelineOffset: CGFloat { rowBottom - weekHeaderHeight }
        var revealedHeight: CGFloat { max(0, viewportHeight - weekHeaderHeight) * fraction }
    }

    /// Which day a horizontal timeline drag should settle on.
    /// `1` is the next day, `-1` the previous, `0` snaps back.
    /// A rightward drag (positive translation) reveals the previous day.
    static func dayPageDirection(translation: CGFloat, velocity: CGFloat, width: CGFloat) -> Int {
        guard width > 1 else { return 0 }
        let predicted = translation + velocity * 0.2
        if predicted <= -width * 0.25 { return 1 }
        if predicted >= width * 0.25 { return -1 }
        return 0
    }

    static var calendar: Calendar {
        var value = BookingCalendar.calendar
        value.firstWeekday = 2
        return value
    }

    static func week(containing date: Date, calendar: Calendar = calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let distance = (calendar.component(.weekday, from: day) - calendar.firstWeekday + 7) % 7
        guard let start = calendar.date(byAdding: .day, value: -distance, to: day) else { return [] }
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    static func monthCells(_ date: Date, calendar: Calendar = calendar) -> [Date?] {
        guard let month = calendar.dateInterval(of: .month, for: date)?.start,
              let days = calendar.range(of: .day, in: .month, for: month) else { return [] }
        let padding = (calendar.component(.weekday, from: month) - calendar.firstWeekday + 7) % 7
        let count = ((padding + days.count + 6) / 7) * 7
        return (0..<count).map { index in
            guard index >= padding, index < padding + days.count else { return nil }
            return calendar.date(byAdding: .day, value: index - padding, to: month)
        }
    }

    struct Item: Identifiable {
        let id: UUID
        let start: Int
        let duration: Int
        var end: Int { min(1440, start + max(1, duration)) }
    }

    struct Placement: Identifiable {
        let item: Item
        var column: Int
        var columns: Int
        var id: UUID { item.id }
    }

    /// Touching boundaries don't overlap. Every connected overlap group
    /// shares a column count so chained collisions remain readable.
    static func placements(_ items: [Item]) -> [Placement] {
        let sorted = items.filter { (0..<1440).contains($0.start) }.sorted {
            if $0.start == $1.start { return $0.id.uuidString < $1.id.uuidString }
            return $0.start < $1.start
        }
        var result: [Placement] = []
        var group: [Placement] = []
        var ends: [Int] = []
        var groupEnd = -1
        func flush() {
            result += group.map { Placement(item: $0.item, column: $0.column, columns: ends.count) }
            group = []
            ends = []
            groupEnd = -1
        }
        for item in sorted {
            if item.start >= groupEnd { flush() }
            let column = ends.firstIndex(where: { $0 <= item.start }) ?? ends.count
            if column == ends.count { ends.append(item.end) } else { ends[column] = item.end }
            group.append(Placement(item: item, column: column, columns: 1))
            groupEnd = max(item.end, groupEnd)
        }
        flush()
        return result
    }
}
