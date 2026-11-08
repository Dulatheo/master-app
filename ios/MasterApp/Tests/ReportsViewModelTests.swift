import Foundation

/// Host-side checks of ReportsViewModel over the in-memory repository: which state a month is in, the income
/// comparison, why a loss is shown, month paging and a failed read.
@main
struct ReportsViewModelTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    private static func page(_ month: String, today: String, income: Int = 0, expenses: Int = 0, previous: Int = 0, done: Int = 0, cancelled: Int = 0) -> ReportMonth {
        var page = MockReportsRepository.empty(month: month, today: today)
        page.incomeMinor = income * 100
        page.expensesMinor = expenses * 100
        page.profitMinor = (income - expenses) * 100
        page.previousIncomeMinor = previous * 100
        page.visits.done = done
        page.visits.cancelled = cancelled
        return page
    }

    @MainActor
    static func main() async {
        let today = "2026-11-04"
        let repository = MockReportsRepository(seed: false, today: { today })
        let viewModel = ReportsViewModel(repository: repository)
        check(viewModel.phase == .loading, "It starts loading")
        await viewModel.load()
        check(viewModel.phase == .loaded && viewModel.month == "2026-11", "The first read names the master's month")
        check(viewModel.isEmpty && viewModel.isCurrentMonth && !viewModel.canGoForward, "A month without visits or expenses is empty and can't go forward")
        await viewModel.shift(by: 1)
        check(viewModel.month == "2026-11", "There is no future month")
        await viewModel.select("2026-12")
        check(viewModel.month == "2026-11", "A future bar can't be picked")

        repository.pages["2026-11"] = page("2026-11", today: today, income: 113_000, previous: 100_000, done: 3)
        await viewModel.load()
        check(!viewModel.isEmpty && !viewModel.hasExpenses && viewModel.profitHint == nil, "Without expenses income leads and nothing is a loss")
        check(viewModel.comparisonPercent == 13, "Income grew 13%")

        repository.pages["2026-10"] = page("2026-10", today: today, income: 50_000, expenses: 80_000, previous: 100_000, done: 2)
        await viewModel.shift(by: -1)
        check(viewModel.month == "2026-10" && viewModel.canGoForward && !viewModel.isCurrentMonth, "Goes to the previous month")
        check(viewModel.comparisonPercent == -50 && viewModel.isProfitNegative, "A halved income and a loss")
        check(viewModel.profitHint == Strings.Report.profitPast, "A finished month says expenses were above income")

        repository.pages["2026-09"] = page("2026-09", today: today, expenses: 30_000)
        await viewModel.select("2026-09")
        check(viewModel.hasExpenses && !viewModel.hasVisits && !viewModel.isEmpty, "Expenses alone still make a report")
        check(viewModel.comparisonPercent == nil, "No comparison when the previous month earned nothing")
        check(viewModel.profitHint == Strings.Report.profitNoVisits, "No visits explains the loss")

        repository.pages["2026-11"] = page("2026-11", today: today, income: 10_000, expenses: 20_000, done: 1)
        await viewModel.select("2026-11")
        check(viewModel.profitHint == Strings.Report.profitCurrent, "A running month may still recover")

        repository.pages["2026-08"] = page("2026-08", today: today, cancelled: 2)
        await viewModel.select("2026-08")
        check(viewModel.hasVisits && !viewModel.hasDoneVisits && !viewModel.isEmpty, "Cancellations alone still show the visits block")

        repository.pages["2026-07"] = {
            var july = page("2026-07", today: today, done: 5)
            july.load.weekdays = [1, 0, 2, 0, 2, 0, 0]
            july.trend[5].incomeMinor = 100
            july.trend[0].incomeMinor = 200
            return july
        }()
        await viewModel.select("2026-07")
        check(viewModel.busiestWeekday == 2, "The first of the fullest weekdays")
        check(viewModel.trendTotalMinor == 300, "The chart's total adds its months")

        repository.fails = true
        await viewModel.shift(by: -1)
        check(viewModel.phase == .failed && viewModel.month == "2026-06", "A failed read shows the error for that month")
        repository.fails = false
        await viewModel.load()
        check(viewModel.phase == .loaded && viewModel.isEmpty, "Retrying recovers")

        check(ReportFormat.shift(month: "2026-01", by: -1) == "2025-12", "Months roll over years")
        check(ReportFormat.signedMoney(-1_200_000).hasPrefix("−"), "A loss has a minus")
        check(ReportFormat.compact(0) == "0", "Nothing earned is zero")
        print("ReportsViewModelTests passed")
    }
}
