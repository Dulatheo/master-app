import Foundation

/// One day of the month's list, with its total.
struct ExpenseDay: Identifiable {
    var day: String
    var totalMinor: Int
    var items: [Expense]
    var id: String { day }
}

/// One category's part of the month.
struct ExpenseShare: Identifiable {
    var category: ExpenseCategory
    var totalMinor: Int
    var percent: Int
    var id: ExpenseCategory { category }
}

/// "Расходы": the month on screen, its loading state and every save. One per open screen,
/// so a sign-out never leaves another master's month behind.
@MainActor
final class ExpensesViewModel: ObservableObject {
    enum Phase: Equatable { case loading, loaded, failed }

    /// The month on screen ("YYYY-MM"); nil until the first answer names the master's current month.
    @Published private(set) var month: String?
    @Published private(set) var page: ExpenseMonth?
    @Published private(set) var phase: Phase = .loading
    /// The master's today ("YYYY-MM-DD"): the server's once it answered.
    @Published private(set) var today = BackendDate.day(Date())
    /// The expense just added, highlighted for a moment.
    @Published private(set) var highlighted: UUID?

    private let repository: ExpensesRepository
    private unowned let requests: RequestCoordinator
    /// False in previews and the mock session: saves skip the request rules.
    private let isRemote: Bool

    init(repository: ExpensesRepository, requests: RequestCoordinator, isRemote: Bool) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
    }

    var currentMonth: String { String(today.prefix(7)) }
    var title: String { ExpenseFormat.month(month ?? currentMonth) }
    /// There is nothing to record in a future month.
    var canGoForward: Bool { (month ?? currentMonth) < currentMonth }

    /// The month's items by day, newest day first, each with its total.
    var days: [ExpenseDay] {
        guard let items = page?.items else { return [] }
        var result: [ExpenseDay] = []
        for item in items {
            if result.last?.day == item.occursOn {
                result[result.count - 1].items.append(item)
                result[result.count - 1].totalMinor += item.amountMinor
            } else {
                result.append(ExpenseDay(day: item.occursOn, totalMinor: item.amountMinor, items: [item]))
            }
        }
        return result
    }

    /// The month's categories, largest first, with whole percents that add up to 100.
    var shares: [ExpenseShare] {
        let categories = page?.categories ?? []
        let percents = ExpenseFormat.percents(categories.map(\.totalMinor))
        return zip(categories, percents).map { ExpenseShare(category: $0.category, totalMinor: $0.totalMinor, percent: $1) }
    }

    // MARK: Reads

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
        let next = ExpenseFormat.shift(month: month ?? currentMonth, by: months)
        guard next <= currentMonth else { return }
        month = next
        page = nil
        await load()
    }

    // MARK: Saves

    /// Creates ([id] nil) or edits an expense, then shows the month it falls in.
    func save(id: UUID?, _ input: ExpenseInput) async -> Bool {
        let before = Set(page?.items.map(\.id) ?? [])
        let saved = await run { try await repository.save(id: id, input) }
        guard saved else { return false }
        let target = String(input.spentOn.prefix(7))
        if id == nil, target != month { month = target; page = nil }
        await load()
        if id == nil, let added = page?.items.first(where: { !before.contains($0.id) }) {
            highlighted = added.id
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if self?.highlighted == added.id { self?.highlighted = nil }
            }
        }
        return true
    }

    func stop(_ id: UUID) async -> Bool {
        guard await run({ try await repository.stop(id) }) else { return false }
        await load()
        return true
    }

    func delete(_ id: UUID) async -> Bool {
        guard await run({ try await repository.delete(id) }) else { return false }
        await load()
        return true
    }

    private func run(_ work: () async throws -> Void) async -> Bool {
        guard isRemote else { return (try? await work()) != nil }
        return await requests.write(work)
    }
}
