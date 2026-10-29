import Combine
import Foundation

/// The History screen: which visits are listed, the totals above them, and paging.
/// The bookings themselves still come from AppState and are passed in by the view.
@MainActor
final class HistoryViewModel: ObservableObject {
    private let store: HistoryStore
    private var storeChanges: AnyCancellable?

    init(store: HistoryStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var isLoading: Bool { store.isLoading }

    /// The loaded visits in [period], newest first. The server decides which are loaded;
    /// the mock session lists every booking.
    /// TODO(arch): bookings come from BookingsStore (module 6).
    func entries(bookings: [Booking], cancelled: Set<UUID>, noShow: Set<UUID>, period: HistoryPeriod) -> [HistoryEntry] {
        AppointmentHistory.entries(store.isRemote ? bookings.filter { store.ids.contains($0.id) } : bookings,
                                   cancelled: cancelled, noShow: noShow, period: period)
    }

    /// The three numbers above the list. The server counts across all pages (revenue in minor
    /// units); the mock session counts the entries it has.
    func totals(of entries: [HistoryEntry]) -> (done: Int, revenue: Int, cancelled: Int) {
        guard store.isRemote else {
            return (entries.filter(\.isDone).count, AppointmentHistory.revenue(entries), entries.filter { !$0.isDone }.count)
        }
        return (store.stats.done, store.stats.revenue / 100, store.stats.cancelled)
    }

    func load(period: HistoryPeriod, filter: HistoryFilter) async { await store.load(period: period, filter: filter) }

    func refresh() async { await store.load() }

    /// Called as a row appears: near the end of the loaded rows, the next page is requested.
    func loadMoreIfNeeded(after id: UUID) {
        guard store.isRemote, let index = store.ids.firstIndex(of: id), index >= store.ids.count - 9 else { return }
        Task { await store.load(more: true) }
    }
}
