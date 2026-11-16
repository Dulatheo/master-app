import Foundation

/// The monthly report: the month on screen and what it shows. One per open screen, so a sign-out never
/// leaves another master's month behind.
@MainActor
final class ReportsViewModel: ObservableObject {
    enum Phase: Equatable { case loading, loaded, failed }

    /// The month on screen ("YYYY-MM"); nil until the first answer names the master's current month.
    @Published private(set) var month: String?
    @Published private(set) var page: ReportMonth?
    @Published private(set) var phase: Phase = .loading
    /// The master's today ("YYYY-MM-DD"): the server's once it answered.
    @Published private(set) var today = BackendDate.day(Date())

    private let repository: ReportsRepository

    init(repository: ReportsRepository) {
        self.repository = repository
    }

    var currentMonth: String { String(today.prefix(7)) }
    var shownMonth: String { month ?? currentMonth }
    var title: String { ReportFormat.title(shownMonth) }
    var isCurrentMonth: Bool { shownMonth == currentMonth }
    /// The report covers what already happened.
    var canGoForward: Bool { shownMonth < currentMonth }

    var hasExpenses: Bool { (page?.expensesMinor ?? 0) > 0 }
    /// Any visit outcome at all: done, cancelled or missed.
    var hasVisits: Bool { (page?.visits).map { $0.done + $0.cancelled + $0.noShow > 0 } ?? false }
    var hasDoneVisits: Bool { (page?.visits.done ?? 0) > 0 }
    /// Free: the money figures, with the rest behind Premium.
    var isLocked: Bool { page?.locked == true }
    /// Neither visits nor expenses: there is nothing to report. A locked month always shows its lock.
    var isEmpty: Bool { phase == .loaded && !isLocked && !hasVisits && !hasExpenses }
    /// Whole percent change of income against the previous month; nil when that month earned nothing.
    var comparisonPercent: Int? {
        guard let page, page.previousIncomeMinor > 0 else { return nil }
        return Int((Double(page.incomeMinor - page.previousIncomeMinor) / Double(page.previousIncomeMinor) * 100).rounded())
    }
    var trendTotalMinor: Int { page?.trend.reduce(0) { $0 + $1.incomeMinor } ?? 0 }
    /// The weekday with the most visits (the first of equals), nil without visits.
    var busiestWeekday: Int? {
        guard let days = page?.load.weekdays, let top = days.max(), top > 0 else { return nil }
        return days.firstIndex(of: top)
    }
    var isProfitNegative: Bool { hasExpenses && (page?.profitMinor ?? 0) < 0 }
    /// Why a month ended below zero; nil otherwise.
    var profitHint: String? {
        guard isProfitNegative else { return nil }
        if (page?.incomeMinor ?? 0) == 0 { return Strings.Report.profitNoVisits }
        return isCurrentMonth ? Strings.Report.profitCurrent : Strings.Report.profitPast
    }

    func load() async {
        if page?.month != month || page == nil { phase = .loading }
        let requested = month
        do {
            let answer = try await repository.month(requested)
            // Each month is its own read, so an older month's answer can arrive after a newer one.
            guard requested == month else { return }
            page = answer
            month = answer.month
            today = answer.today
            phase = .loaded
        } catch is CancellationError {
        } catch {
            if requested == month { phase = .failed }
        }
    }

    func shift(by months: Int) async {
        await select(ReportFormat.shift(month: shownMonth, by: months))
    }

    /// Shows [target]; a future month or the one on screen does nothing.
    func select(_ target: String) async {
        guard target <= currentMonth, target != month else { return }
        month = target
        page = nil
        await load()
    }
}
