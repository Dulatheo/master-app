import Foundation

/// The History screen's loaded pages: which bookings are in the list, the server's totals and the
/// cursor of the next page. The bookings themselves stay in AppState until BookingsStore (module 6).
/// AppState owns this store because its refreshes re-read the first page after a save.
@MainActor
final class HistoryStore: ObservableObject {
    @Published private(set) var ids: [UUID] = []
    @Published private(set) var cursor: String?
    @Published private(set) var stats = HistoryStats(done: 0, cancelled: 0, revenue: 0)
    @Published private(set) var isLoading = false
    /// True after the first successful screen load; from then on refreshes re-read the first page.
    private(set) var isLoaded = false

    /// False in previews and the mock session: there is nothing to fetch.
    let isRemote: Bool
    private let repository: HistoryRepository
    private unowned let requests: RequestCoordinator
    private let onPage: (HistoryPage) -> Void
    private var period: HistoryPeriod = .month
    private var filter: HistoryFilter = .all
    private var generation = 0

    /// [onPage] puts a page's bookings into the shared booking list and sets the month's count.
    /// TODO(arch): moves to BookingsStore (module 6).
    init(repository: HistoryRepository, requests: RequestCoordinator, isRemote: Bool, onPage: @escaping (HistoryPage) -> Void) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.onPage = onPage
    }

    // MARK: Reads

    /// Loads a page. A new [period] or [filter] empties the list first; [more] appends the next page.
    /// A response made stale by a newer load is dropped without an error.
    func load(period: HistoryPeriod? = nil, filter: HistoryFilter? = nil, more: Bool = false) async {
        guard isRemote else { return }
        if more && (isLoading || cursor == nil) { return }
        let nextPeriod = period ?? self.period
        let nextFilter = filter ?? self.filter
        if nextPeriod != self.period || nextFilter != self.filter { ids = []; cursor = nil }
        self.period = nextPeriod; self.filter = nextFilter
        generation += 1
        let current = generation
        let after = more ? cursor : nil
        isLoading = true
        defer { if current == generation { isLoading = false } }
        do {
            let page = try await repository.page(period: nextPeriod, filter: nextFilter, cursor: after)
            guard current == generation else { return }
            apply(page, more: more)
            isLoaded = true
        } catch is CancellationError {
        } catch { if current == generation { requests.report(error) } }
    }

    // MARK: Updates from AppState
    // TODO(arch): AppState calls these until Session leaves it (module 8).

    /// Starts a background re-read of the first page and returns its path; a load still in
    /// flight is dropped and its spinner ends here, since the dropped load no longer can.
    /// AppState reads it with its own error handling, then calls `apply`.
    func beginRefresh() -> String {
        generation += 1
        isLoading = false
        return BackendHistoryRepository.path(period: period, filter: filter)
    }

    func apply(_ page: HistoryPage, more: Bool = false) {
        let pageIDs = page.items.map(\.id)
        ids = more ? ids + pageIDs.filter { !ids.contains($0) } : pageIDs
        cursor = page.nextCursor
        stats = page.stats
        isLoading = false
        onPage(page)
    }

    /// Sign-out empties the list; the totals, period and filter stay as they were.
    func reset() {
        isLoaded = false
        generation += 1
        ids = []
        cursor = nil
        isLoading = false
    }
}
