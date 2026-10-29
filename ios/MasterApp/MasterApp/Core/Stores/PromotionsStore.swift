import Foundation

/// The master's promotions, shared by the Promotions screen, the More row and the booking form.
@MainActor
final class PromotionsStore: ObservableObject {
    @Published private(set) var promotions: [Promotion] = []
    /// The master's today ("YYYY-MM-DD") the promotions were sorted against.
    @Published private(set) var today = BackendDate.day(Date())

    /// False in previews and the mock session: there is nothing to fetch.
    let isRemote: Bool
    private let repository: PromotionsRepository
    private unowned let requests: RequestCoordinator

    init(repository: PromotionsRepository, requests: RequestCoordinator, isRemote: Bool) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
    }

    // MARK: Reads

    /// All promotions and the master's today, for sorting and for the booking form.
    func load() async {
        guard isRemote else { return }
        do {
            let page = try await repository.list()
            promotions = page.items
            today = page.today
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    /// Promotions a visit on [date] can use, oldest first (the server's tie order).
    func promotions(on date: Date) -> [Promotion] {
        let day = BackendDate.day(date)
        return promotions.filter { $0.covers(day) }.sorted { ($0.startsOn, $0.id.uuidString) < ($1.startsOn, $1.id.uuidString) }
    }

    var activeCount: Int { promotions.filter { $0.status(today: today) == .active }.count }

    // MARK: Saves

    /// Creates ([id] nil) or edits a promotion; existing bookings keep their discount.
    func save(id: UUID?, _ input: PromotionInput) async -> Bool {
        await run {
            let saved = try await repository.save(id: id, input)
            promotions.removeAll { $0.id == saved.id }
            promotions.append(saved)
        }
    }

    func stop(_ id: UUID) async -> Bool {
        await run {
            let saved = try await repository.stop(id)
            if let index = promotions.firstIndex(where: { $0.id == id }) { promotions[index] = saved }
        }
    }

    func delete(_ id: UUID) async -> Bool {
        await run {
            try await repository.delete(id)
            promotions.removeAll { $0.id == id }
        }
    }

    /// The mock session never took the busy lock and never failed (as before the split).
    private func run(_ work: () async throws -> Void) async -> Bool {
        guard isRemote else { try? await work(); return true }
        return await requests.write(work)
    }

    // MARK: Updates from AppState
    // TODO(arch): AppState calls this until Session leaves it (module 8).

    /// Sign-out empties the list; the master's today stays as it was.
    func reset() {
        promotions = []
    }
}
