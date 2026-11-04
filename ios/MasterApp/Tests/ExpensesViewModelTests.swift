import Foundation

/// Host-side checks of ExpensesViewModel over the in-memory repository, which follows the server's
/// month rules: days and totals, percents, month paging, monthly repeats, stopping and deleting.
@main
struct ExpensesViewModelTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private static func input(_ amount: Int, _ category: ExpenseCategory, _ day: String, repeat mode: String = "none", note: String = "") -> ExpenseInput {
        ExpenseInput(amountMinor: amount * 100, category: category, spentOn: day, note: note, repeat: mode)
    }

    @MainActor
    static func main() async {
        // Largest remainder: whole percents always add up to 100.
        check(ExpenseFormat.percents([120_000, 60_000, 32_000, 25_000, 22_700, 2_400]) == [46, 23, 12, 9, 9, 1], "The design's split")
        check(ExpenseFormat.percents([1, 1, 1]).reduce(0, +) == 100, "Thirds add up to 100")
        check(ExpenseFormat.percents([]) == [] && ExpenseFormat.percents([0]) == [0], "Nothing spent has no shares")
        check(ExpenseFormat.shift(month: "2026-01", by: -1) == "2025-12" && ExpenseFormat.shift(month: "2026-12", by: 1) == "2027-01", "Months roll over years")
        check(ExpenseFormat.nextOccurrence(spentOn: "2026-01-31", today: "2026-02-10") == "2026-02-28", "The next rent falls on February's last day")
        check(ExpenseFormat.nextOccurrence(spentOn: "2026-11-01", today: "2026-11-04") == "2026-12-01", "After this month's day, the next is next month")
        check(ExpenseFormat.nextOccurrence(spentOn: "2026-11-10", today: "2026-11-04") == "2026-11-10", "Before this month's day, it is this month")
        check(ExpenseFormat.grouped("18500").filter(\.isNumber) == "18500", "Grouping keeps the digits")
        let emoji = String(repeating: "💅", count: 101)
        check(ExpenseFormat.limited(emoji).utf16.count == 200 && ExpenseFormat.limited(emoji).count == 100, "A note is cut at 200 UTF-16 units, whole emoji only")
        check(ExpenseFormat.limited("Гель-лак") == "Гель-лак", "A short note is kept")

        let dependencies = AppDependencies()
        var today = "2026-11-04"
        let repository = MockExpensesRepository(seed: false, today: { today })
        let viewModel = ExpensesViewModel(repository: repository, requests: dependencies.session, isRemote: false)
        check(viewModel.phase == .loading, "It starts loading")
        await viewModel.load()
        check(viewModel.phase == .loaded && viewModel.month == "2026-11" && viewModel.today == today, "The first read names the master's month and today")
        check(viewModel.days.isEmpty && viewModel.page?.totalMinor == 0 && !viewModel.canGoForward, "An empty current month can't go forward")

        check(await viewModel.save(id: nil, input(120_000, .rent, "2026-10-31", repeat: "monthly", note: "Аренда кресла")), "Saves rent")
        check(viewModel.month == "2026-10", "A new expense in another month shows that month")
        check(viewModel.highlighted != nil, "The new row is highlighted")
        await viewModel.shift(by: 1)
        check(viewModel.month == "2026-11" && viewModel.page?.items.map(\.occursOn) == ["2026-11-30"], "Rent from the 31st falls on November 30")
        await viewModel.shift(by: 1)
        check(viewModel.month == "2026-11", "There is no future month")

        check(await viewModel.save(id: nil, input(18_500, .materials, "2026-11-03", note: "Гель-лаки")), "Saves materials")
        check(await viewModel.save(id: nil, input(4_200, .materials, "2026-11-04")), "Saves more materials")
        check(await viewModel.save(id: nil, input(2_400, .transport, "2026-11-04")), "Saves a taxi")
        let days = viewModel.days
        check(days.map(\.day) == ["2026-11-30", "2026-11-04", "2026-11-03"], "Days run newest first")
        check(days[1].items.map(\.category) == [.transport, .materials] && days[1].totalMinor == 660_000, "Within a day the last added comes first, with the day's total")
        check(viewModel.shares.map(\.category) == [.rent, .materials, .transport] && viewModel.shares.map(\.totalMinor) == [12_000_000, 2_270_000, 240_000],
              "Categories run from the largest")
        check(viewModel.shares.map(\.percent).reduce(0, +) == 100, "The shares add up to 100%")
        check(viewModel.page?.totalMinor == 14_510_000, "The month's total")

        // Stopping keeps this month and the ones before; a later month has no rent.
        let rent = viewModel.page!.items.first { $0.category == .rent }!
        check(await viewModel.stop(rent.id), "Stops the rent")
        let stopped = viewModel.page!.items.first { $0.id == rent.id }!
        check(stopped.isStopped && stopped.stoppedOn == today, "This month keeps it, marked stopped")
        today = "2026-12-02"
        await viewModel.load()
        check(viewModel.canGoForward, "A new month began")
        await viewModel.shift(by: 1)
        check(viewModel.month == "2026-12" && viewModel.days.isEmpty, "No rent after the month it was stopped in")

        // Editing with repeating on resumes it, and the change reaches every month.
        check(await viewModel.save(id: rent.id, input(130_000, .rent, "2026-10-31", repeat: "monthly")), "Resumes the rent")
        check(viewModel.page?.items.first?.amountMinor == 13_000_000 && viewModel.page?.items.first?.isStopped == false, "Resumed in December with the new amount")
        await viewModel.shift(by: -2)
        check(viewModel.page?.items.first?.amountMinor == 13_000_000, "October has the new amount too")

        // Deleting a monthly expense removes it everywhere.
        check(await viewModel.delete(rent.id), "Deletes the rent")
        check(viewModel.days.isEmpty, "October is empty")
        await viewModel.shift(by: 1)
        check(viewModel.page?.items.allSatisfy { $0.category != .rent } == true, "November has no rent")
        print("ExpensesViewModelTests passed")
    }
}
