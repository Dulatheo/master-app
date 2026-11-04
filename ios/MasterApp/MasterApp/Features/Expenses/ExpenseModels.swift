import Foundation

/// The fixed categories of Expenses. The server keeps the code; the apps own the copy, icon and color
/// (the icon and colors are in `ExpensesView.swift`).
enum ExpenseCategory: String, Codable, CaseIterable, Identifiable {
    case materials, rent, advertising, education, tools, transport, other

    var id: String { rawValue }
    var title: String { Strings.Expenses.categoryName(rawValue) }
}

/// One expense as it occurs in the month that was read. A monthly one has the same id in every month.
struct Expense: Codable, Identifiable, Hashable {
    var id: UUID
    var amountMinor: Int
    var category: ExpenseCategory
    var note: String
    /// The first day ("YYYY-MM-DD"); a monthly expense repeats on its day of the month.
    var spentOn: String
    var repeatMonthly: Bool
    /// "Stop repeating" was pressed on this day: its month is the last with an occurrence.
    var stoppedOn: String?
    /// The day it falls on in the month that was read.
    var occursOn: String

    var isStopped: Bool { repeatMonthly && stoppedOn != nil }
    /// The note, or the category when there is none: how confirmations name it.
    var name: String { note.isEmpty ? category.title : note }
}

struct ExpenseCategoryTotal: Codable, Hashable {
    var category: ExpenseCategory
    var totalMinor: Int
}

/// One month of Expenses: newest first, with the master's today ("YYYY-MM-DD").
struct ExpenseMonth: Codable {
    var month: String
    var today: String
    var totalMinor: Int
    var categories: [ExpenseCategoryTotal]
    var items: [Expense]
}

/// A save: `repeat` is "none", "monthly" (also resumes a stopped one) or "stopped" (keeps it stopped).
struct ExpenseInput: Encodable, Equatable {
    var amountMinor: Int
    var category: ExpenseCategory
    var spentOn: String
    var note: String
    var `repeat`: String
}

/// The answer to a save: the expense as stored, without a month to occur in.
struct SavedExpense: Decodable {
    var id: UUID
}

enum ExpenseFormat {
    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "262 100 ₸" from minor units.
    static func money(_ minor: Int) -> String { BookingCalendar.money(minor / 100) }

    /// "November 2026" for "2026-11".
    static func month(_ month: String) -> String {
        guard let date = BackendDate.parseDay(month + "-01") else { return month }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).month(.wide).year()).capitalized(with: locale)
    }

    /// "November 3".
    static func day(_ day: String) -> String {
        guard let date = BackendDate.parseDay(day) else { return day }
        return date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.wide))
    }

    /// A list's day header: "Today", "Yesterday" or "November 2".
    static func header(_ day: String, today: String) -> String {
        if day == today { return Strings.Expenses.today }
        if day == shift(today, days: -1) { return Strings.Expenses.yesterday }
        return self.day(day)
    }

    /// The sheet's date row: "Today, November 4", "Yesterday, November 3" or "November 2".
    static func dateRow(_ day: String, today: String) -> String {
        if day == today { return Strings.Expenses.todayDate(day: self.day(day)) }
        if day == shift(today, days: -1) { return Strings.Expenses.yesterdayDate(day: self.day(day)) }
        return self.day(day)
    }

    static func shift(_ day: String, days: Int) -> String {
        guard let date = BackendDate.parseDay(day), let moved = BookingCalendar.calendar.date(byAdding: .day, value: days, to: date) else { return day }
        return BackendDate.day(moved)
    }

    /// "2026-11" moved by [months].
    static func shift(month: String, by months: Int) -> String {
        guard let date = BackendDate.parseDay(month + "-01"), let moved = BookingCalendar.calendar.date(byAdding: .month, value: months, to: date) else { return month }
        return String(BackendDate.day(moved).prefix(7))
    }

    /// The day a monthly expense starting on [spentOn] next occurs after [today].
    static func nextOccurrence(spentOn: String, today: String) -> String {
        let calendar = BookingCalendar.calendar
        guard let first = BackendDate.parseDay(spentOn) else { return spentOn }
        let wanted = calendar.component(.day, from: first)
        var month = String(max(spentOn, today).prefix(7))
        for _ in 0..<3 {
            if let start = BackendDate.parseDay(month + "-01"), let days = calendar.range(of: .day, in: .month, for: start)?.count,
               let date = calendar.date(byAdding: .day, value: min(wanted, days) - 1, to: start) {
                let day = BackendDate.day(date)
                if day > today && day >= spentOn { return day }
            }
            month = shift(month: month, by: 1)
        }
        return spentOn
    }

    /// Whole percents of [totals] that always add up to 100: largest remainder first.
    static func percents(_ totals: [Int]) -> [Int] {
        let sum = totals.reduce(0, +)
        guard sum > 0 else { return totals.map { _ in 0 } }
        let exact = totals.map { Double($0) * 100 / Double(sum) }
        var result = exact.map { Int($0.rounded(.down)) }
        let order = exact.indices.sorted { exact[$0] - Double(result[$0]) > exact[$1] - Double(result[$1]) }
        for index in order.prefix(100 - result.reduce(0, +)) { result[index] += 1 }
        return result
    }

    /// [text] cut to [max] UTF-16 units, the way the server (and Android) counts, never splitting a character:
    /// an emoji counts twice, so a note iOS calls 101 characters can already be too long.
    static func limited(_ text: String, to max: Int = 200) -> String {
        var units = 0
        return String(text.prefix { character in
            units += character.utf16.count
            return units <= max
        })
    }

    /// "18 500" while typing: whole tenge, grouped by thousands.
    static func grouped(_ digits: String) -> String {
        guard let value = Int(digits) else { return "" }
        return value.formatted(.number.grouping(.automatic).locale(Locale(identifier: "ru")))
    }
}
