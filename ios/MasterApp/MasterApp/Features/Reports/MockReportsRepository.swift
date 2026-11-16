import Foundation

/// An in-memory report for previews and the mock session. A month it has no page for answers empty, as the server does.
final class MockReportsRepository: ReportsRepository {
    struct Unavailable: Error {}

    var pages: [String: ReportMonth] = [:]
    var fails = false
    private let today: () -> String

    init(seed: Bool = true, today: @escaping () -> String = { BackendDate.day(Date()) }) {
        self.today = today
        guard seed else { return }
        let day = today()
        let month = String(day.prefix(7))
        pages[month] = Self.sample(month: month, today: day)
    }

    /// A busy month: the seeded preview, and what the locked report blurs on Free.
    static func sample(month: String, today: String) -> ReportMonth {
        var page = Self.empty(month: month, today: today)
        let income = [410_000, 465_000, 498_000, 521_000, 540_000, 612_000].map { $0 * 100 }
        page.trend = zip(page.trend, income).map { ReportTrendPoint(month: $0.month, incomeMinor: $1) }
        page.incomeMinor = 61_200_000
        page.expensesMinor = 24_800_000
        page.profitMinor = 36_400_000
        page.previousIncomeMinor = 54_000_000
        page.visits = ReportVisits(done: 78, cancelled: 6, noShow: 3, averageMinor: 784_600, noShowLossMinor: 2_400_000)
        page.load = ReportLoad(weekdays: [9, 11, 12, 13, 16, 14, 3], busiest: ReportBusiestSlot(weekday: 4, startHour: 16, endHour: 19))
        page.clients = ReportClients(new: 9, returning: 43, lapsed: 14)
        page.topServices = [
            ReportService(name: "Маникюр с покрытием", color: "#BE185D", count: 41, totalMinor: 28_700_000),
            ReportService(name: "Педикюр", color: "#2563EB", count: 18, totalMinor: 16_200_000),
            ReportService(name: "Наращивание", color: "#7C3AED", count: 9, totalMinor: 10_800_000),
            ReportService(name: "Укрепление", color: "#B45309", count: 10, totalMinor: 7_100_000),
        ]
        return page
    }

    func month(_ month: String?) async throws -> ReportMonth {
        if fails { throw Unavailable() }
        let today = today()
        let month = month ?? String(today.prefix(7))
        var page = pages[month] ?? Self.empty(month: month, today: today)
        page.today = today
        return page
    }

    static func empty(month: String, today: String) -> ReportMonth {
        ReportMonth(month: month, today: today, locked: false, incomeMinor: 0, expensesMinor: 0, profitMinor: 0, previousIncomeMinor: 0,
                    trend: (0..<6).reversed().map { ReportTrendPoint(month: ReportFormat.shift(month: month, by: -$0), incomeMinor: 0) },
                    visits: ReportVisits(done: 0, cancelled: 0, noShow: 0, averageMinor: 0, noShowLossMinor: 0),
                    load: ReportLoad(weekdays: Array(repeating: 0, count: 7), busiest: nil),
                    clients: ReportClients(new: 0, returning: 0, lapsed: month == String(today.prefix(7)) ? 0 : nil), topServices: [])
    }
}
