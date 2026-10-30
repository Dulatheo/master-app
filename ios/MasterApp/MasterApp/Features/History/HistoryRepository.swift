import Foundation

/// Past appointments in feature terms. Reads only; there is nothing to save.
@MainActor
protocol HistoryRepository: AnyObject {
    /// One page of history for [period] and [filter]; [cursor] is the previous page's `nextCursor`.
    func page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?) async throws -> HistoryPage
}

final class BackendHistoryRepository: HistoryRepository {
    private unowned let requests: RequestCoordinator

    init(requests: RequestCoordinator) {
        self.requests = requests
    }

    /// The first page when [cursor] is nil; the cursor is sent as the server gave it.
    static func path(period: HistoryPeriod, filter: HistoryFilter, cursor: String? = nil) -> String {
        "history?period=\(period.apiValue)&filter=\(filter.apiValue)&limit=20" + (cursor.map { "&cursor=\($0)" } ?? "")
    }

    func page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?) async throws -> HistoryPage {
        try await requests.read(Self.path(period: period, filter: filter, cursor: cursor))
    }
}
