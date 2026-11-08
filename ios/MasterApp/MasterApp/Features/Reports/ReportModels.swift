import Foundation

struct ReportTrendPoint: Codable, Hashable, Identifiable {
    var month: String
    var incomeMinor: Int
    var id: String { month }
}

struct ReportVisits: Codable, Hashable {
    var done: Int
    var cancelled: Int
    var noShow: Int
    var averageMinor: Int
    var noShowLossMinor: Int
}

/// The fullest three-hour slot; [weekday] 0 is Monday.
struct ReportBusiestSlot: Codable, Hashable {
    var weekday: Int
    var startHour: Int
    var endHour: Int
}

struct ReportLoad: Codable, Hashable {
    /// Completed visits per weekday, Monday first.
    var weekdays: [Int]
    var busiest: ReportBusiestSlot?
}

struct ReportClients: Codable, Hashable {
    var new: Int
    var returning: Int
    /// As of today, so only the current month has it.
    var lapsed: Int?
}

struct ReportService: Codable, Hashable, Identifiable {
    var name: String
    var color: String?
    var count: Int
    var totalMinor: Int
    var id: String { name }
}

/// One month of the report, with the master's today ("YYYY-MM-DD").
struct ReportMonth: Codable {
    var month: String
    var today: String
    var incomeMinor: Int
    var expensesMinor: Int
    var profitMinor: Int
    var previousIncomeMinor: Int
    /// Six months, the last one is [month].
    var trend: [ReportTrendPoint]
    var visits: ReportVisits
    var load: ReportLoad
    var clients: ReportClients
    var topServices: [ReportService]
}

enum ReportFormat {
    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "262 100 ₸" from minor units.
    static func money(_ minor: Int) -> String { BookingCalendar.money(minor / 100) }

    /// "−12 000 ₸" for a loss.
    static func signedMoney(_ minor: Int) -> String { (minor < 0 ? "−" : "") + money(abs(minor)) }

    /// A bar's label: "612 тыс", "1,2 млн" or "0".
    static func compact(_ minor: Int) -> String {
        let tenge = minor / 100
        if tenge <= 0 { return "0" }
        if tenge >= 1_000_000 {
            let value = (Double(tenge) / 1_000_000).formatted(.number.precision(.fractionLength(1)).locale(locale))
            return Strings.Report.millions(value)
        }
        return Strings.Report.thousands(String(Int((Double(tenge) / 1_000).rounded())))
    }

    /// "November 2026" for "2026-11".
    static func title(_ month: String) -> String {
        guard let date = BackendDate.parseDay(month + "-01") else { return month }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).month(.wide).year()).capitalized(with: locale)
    }

    /// "November" for "2026-11".
    static func monthName(_ month: String) -> String {
        guard let date = BackendDate.parseDay(month + "-01") else { return month }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).month(.wide)).capitalized(with: locale)
    }

    /// A bar's month: "окт" for "2026-10".
    static func shortMonth(_ month: String) -> String {
        guard let date = BackendDate.parseDay(month + "-01") else { return month }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).month(.abbreviated)).replacingOccurrences(of: ".", with: "")
    }

    /// "November 4".
    static func day(_ day: String) -> String {
        guard let date = BackendDate.parseDay(day) else { return day }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.wide))
    }

    private static func weekdayDate(_ weekday: Int) -> Date? { BackendDate.parseDay("2024-01-0\(weekday + 1)") } // January 1, 2024 is a Monday.

    /// "Пн" for 0.
    static func weekdayShort(_ weekday: Int) -> String {
        guard let date = weekdayDate(weekday) else { return "" }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).weekday(.abbreviated)).replacingOccurrences(of: ".", with: "").capitalized(with: locale)
    }

    /// "Суббота, 16:00–19:00".
    static func busiest(_ slot: ReportBusiestSlot) -> String {
        let name = weekdayDate(slot.weekday)?.formatted(BookingCalendar.formatStyle.locale(locale).weekday(.wide)).capitalized(with: locale) ?? ""
        return String(format: "%@, %02d:00–%02d:00", name, slot.startHour, slot.endHour)
    }

    /// "2026-11" moved by [months].
    static func shift(month: String, by months: Int) -> String {
        guard let date = BackendDate.parseDay(month + "-01"), let moved = BookingCalendar.calendar.date(byAdding: .month, value: months, to: date) else { return month }
        return String(BackendDate.day(moved).prefix(7))
    }
}
