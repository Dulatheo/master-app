import Foundation

/// One row in the Schedule day list -- either a booked appointment or a
/// blocked-off break.
///
/// **Data residency:** for a booking row, `title` (the client's name) and
/// `additionalInfo` (a free-text client note, occasionally health-adjacent)
/// are Kazakhstani personal data -- see `Client`/`TodayAppointment` for
/// the same note. A "Break" row carries neither, since it isn't tied to
/// a client at all.
struct ScheduleEntry: Identifiable {
    let id = UUID()
    let time: String
    let title: String
    let subtitle: String
    let price: String?
    let isBreak: Bool
    let additionalInfo: String?
}

/// Static mock data for the Schedule screen. Kept intentionally small:
/// only "today" has entries, matching the same day Home shows -- other
/// days render the empty state rather than fabricating a full month of
/// fake bookings.
enum ScheduleMocks {
    static let weekdaySymbols = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]

    static let todayEntries: [ScheduleEntry] = [
        ScheduleEntry(time: "10:00", title: "Aisulu T.", subtitle: "Root coloring · 1 h 30 min", price: "12 000 ₸", isBreak: false, additionalInfo: "Please avoid getting color on the forehead — I have sensitive skin."),
        ScheduleEntry(time: "12:30", title: "Gulmira A.", subtitle: "Haircut + styling · 1 h", price: "9 000 ₸", isBreak: false, additionalInfo: "I would like to keep the length."),
        ScheduleEntry(time: "13:30", title: "Break", subtitle: "30 min", price: nil, isBreak: true, additionalInfo: nil),
        ScheduleEntry(time: "15:00", title: "Elena S.", subtitle: "Manicure · 45 min", price: "7 000 ₸", isBreak: false, additionalInfo: "I have a small cuticle sensitivity on my right hand. Please use a gentle file and avoid strong pressure around the ring finger."),
    ]
}
