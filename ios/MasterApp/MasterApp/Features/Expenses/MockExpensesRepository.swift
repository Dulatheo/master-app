import Foundation

/// In-memory expenses for previews and the mock session, with the server's month rules.
final class MockExpensesRepository: ExpensesRepository {
    struct Missing: Error {}

    private struct Row {
        var id: UUID
        var input: ExpenseInput
        var stoppedOn: String?
    }

    private var rows: [Row]
    private let today: () -> String

    init(seed: Bool = true, today: @escaping () -> String = { BackendDate.day(Date()) }) {
        self.today = today
        guard seed else { rows = []; return }
        let day = today()
        let first = String(day.prefix(7)) + "-01"
        func row(_ amount: Int, _ category: ExpenseCategory, _ days: Int, _ note: String, monthly: Bool = false) -> Row {
            let spentOn = max(first, ExpenseFormat.shift(day, days: -days))
            return Row(id: UUID(), input: ExpenseInput(amountMinor: amount * 100, category: category, spentOn: spentOn, note: note, repeat: monthly ? "monthly" : "none"))
        }
        rows = [
            row(120_000, .rent, 40, "Аренда кресла", monthly: true),
            row(60_000, .education, 3, "Курс по архитектуре бровей"),
            row(25_000, .advertising, 2, "Таргет в Instagram"),
            row(32_000, .tools, 1, "Новая лампа"),
            row(18_500, .materials, 1, "Гель-лаки, 5 шт."),
            row(4_200, .materials, 0, "Перчатки, салфетки"),
            row(2_400, .transport, 0, "Такси до салона"),
        ]
    }

    func month(_ month: String?) async throws -> ExpenseMonth {
        let today = today()
        let month = month ?? String(today.prefix(7))
        let items: [Expense] = rows.reversed().compactMap { row in
            guard let day = Self.occurrence(row, in: month) else { return nil }
            return Expense(id: row.id, amountMinor: row.input.amountMinor, category: row.input.category, note: row.input.note,
                           spentOn: row.input.spentOn, repeatMonthly: row.input.repeat != "none", stoppedOn: row.stoppedOn, occursOn: day)
        }
        .enumerated().sorted { ($0.element.occursOn, -$0.offset) > ($1.element.occursOn, -$1.offset) }.map(\.element)
        var totals: [ExpenseCategory: Int] = [:]
        for item in items { totals[item.category, default: 0] += item.amountMinor }
        let categories = totals.map { ExpenseCategoryTotal(category: $0.key, totalMinor: $0.value) }.sorted {
            ($0.totalMinor, ExpenseCategory.allCases.firstIndex(of: $1.category)!) > ($1.totalMinor, ExpenseCategory.allCases.firstIndex(of: $0.category)!)
        }
        return ExpenseMonth(month: month, today: today, totalMinor: items.reduce(0) { $0 + $1.amountMinor }, categories: categories, items: items)
    }

    func save(id: UUID?, _ input: ExpenseInput) async throws {
        guard let id else { rows.append(Row(id: UUID(), input: input)); return }
        guard let index = rows.firstIndex(where: { $0.id == id }) else { throw Missing() }
        // As on the server: a stop day never falls before the (new) first day.
        rows[index].stoppedOn = input.repeat == "stopped" ? max(rows[index].stoppedOn ?? today(), input.spentOn) : nil
        rows[index].input = input
    }

    func stop(_ id: UUID) async throws {
        guard let index = rows.firstIndex(where: { $0.id == id }), rows[index].input.repeat != "none" else { throw Missing() }
        rows[index].stoppedOn = rows[index].stoppedOn ?? today()
        rows[index].input.repeat = "stopped"
    }

    func delete(_ id: UUID) async throws {
        rows.removeAll { $0.id == id }
    }

    /// The server's rule: a monthly expense falls on its day (the month's last day when shorter) from its
    /// first month through the month it was stopped in.
    private static func occurrence(_ row: Row, in month: String) -> String? {
        let spentOn = row.input.spentOn
        if row.input.repeat == "none" { return spentOn.hasPrefix(month) ? spentOn : nil }
        if let stopped = row.stoppedOn, String(stopped.prefix(7)) < month { return nil }
        guard let start = BackendDate.parseDay(month + "-01"),
              let days = BookingCalendar.calendar.range(of: .day, in: .month, for: start)?.count,
              let wanted = Int(spentOn.suffix(2)),
              let date = BookingCalendar.calendar.date(byAdding: .day, value: min(wanted, days) - 1, to: start) else { return nil }
        let day = BackendDate.day(date)
        return day < spentOn ? nil : day
    }
}
