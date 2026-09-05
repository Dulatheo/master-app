import Foundation

/// One row in the Schedule day list -- either a booked appointment or a
/// blocked-off break.
struct ScheduleEntry: Identifiable {
    let id = UUID()
    let time: String
    let title: String
    let subtitle: String
    let price: String?
    let isBreak: Bool
}

/// Static mock data for the Schedule screen. Kept intentionally small:
/// only "today" has entries, matching the same day Home shows -- other
/// days render the empty state rather than fabricating a full month of
/// fake bookings.
enum ScheduleMocks {
    static let weekdaySymbols = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static let todayEntries: [ScheduleEntry] = [
        ScheduleEntry(time: "10:00", title: "Aisulu T.", subtitle: "Root coloring · 1 h 30 min", price: "12 000 ₸", isBreak: false),
        ScheduleEntry(time: "12:30", title: "Gulmira A.", subtitle: "Haircut + styling · 1 h", price: "9 000 ₸", isBreak: false),
        ScheduleEntry(time: "13:30", title: "Break", subtitle: "30 min", price: nil, isBreak: true),
        ScheduleEntry(time: "15:00", title: "Elena S.", subtitle: "Manicure · 45 min", price: "7 000 ₸", isBreak: false),
    ]
}
