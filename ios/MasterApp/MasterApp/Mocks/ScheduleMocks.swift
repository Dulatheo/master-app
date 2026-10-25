import Foundation

/// One row in the Schedule day list -- either a booked appointment or a
/// blocked-off break.
struct ScheduleEntry: Identifiable {
    var id = UUID()
    let time: String
    let title: String
    let subtitle: String
    let price: String?
    /// Before the discount, shown struck through above [price]; nil without one.
    var fullPrice: String? = nil
    let isBreak: Bool
    let additionalInfo: String?
    var durationMinutes: Int = 30
    var workplace: String? = nil
    var serviceColor: String = "#0F766E"
    /// Set for real bookings; drives the cancelled / no-show row styling.
    var status: AppointmentStatus? = nil
    /// Timeline block detail: "10:15 – 10:45 · Стрижка".
    var details: String = ""
    var isOff: Bool { status?.isOff ?? false }
}

/// Static mock data for the Schedule screen. Kept intentionally small:
/// only "today" has entries, matching the same day Home shows -- other
/// days render the empty state rather than fabricating a full month of
/// fake bookings.
enum ScheduleMocks {
    static var weekdaySymbols: [String] {
        [
            L("weekday.mon"), L("weekday.tue"), L("weekday.wed"), L("weekday.thu"),
            L("weekday.fri"), L("weekday.sat"), L("weekday.sun"),
        ]
    }

    static let todayEntries: [ScheduleEntry] = [
        ScheduleEntry(time: "10:00", title: "Айсулу Т.", subtitle: "Окрашивание корней · 1 ч 30 мин", price: "12 000 ₸", isBreak: false, additionalInfo: "Пожалуйста, не наносите краску на кожу лба — у меня чувствительная кожа."),
        ScheduleEntry(time: "12:30", title: "Гульмира А.", subtitle: "Стрижка и укладка · 1 ч", price: "9 000 ₸", isBreak: false, additionalInfo: "Хотелось бы сохранить длину."),
        ScheduleEntry(time: "13:30", title: Strings.Schedule.breakLabel, subtitle: Strings.Common.minutesShort(30), price: nil, isBreak: true, additionalInfo: nil),
        ScheduleEntry(time: "15:00", title: "Елена С.", subtitle: "Маникюр · 45 мин", price: "7 000 ₸", isBreak: false, additionalInfo: "У меня небольшая чувствительность кутикулы на правой руке. Пожалуйста, используйте мягкую пилку и не давите сильно возле безымянного пальца."),
    ]
}
