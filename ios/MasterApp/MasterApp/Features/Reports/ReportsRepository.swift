import Foundation

/// The monthly report in feature terms.
@MainActor
protocol ReportsRepository: AnyObject {
    /// One month ("YYYY-MM"), or the master's current month when [month] is nil.
    func month(_ month: String?) async throws -> ReportMonth
}

final class BackendReportsRepository: ReportsRepository {
    private unowned let requests: RequestCoordinator

    init(requests: RequestCoordinator) {
        self.requests = requests
    }

    func month(_ month: String?) async throws -> ReportMonth {
        try await requests.read(month.map { "reports/month?month=\($0)" } ?? "reports/month")
    }
}
