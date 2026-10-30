import Foundation

/// An empty history for previews and the mock session: the store skips `page` when it is not remote.
final class MockHistoryRepository: HistoryRepository {
    func page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?) async throws -> HistoryPage {
        HistoryPage(items: [], monthDone: 0, nextCursor: nil, stats: HistoryStats(done: 0, cancelled: 0, revenue: 0))
    }
}
