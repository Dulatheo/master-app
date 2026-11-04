import Foundation

/// "Расходы" in feature terms. Callers wrap saves in `RequestCoordinator.write`.
@MainActor
protocol ExpensesRepository: AnyObject {
    /// One month ("YYYY-MM"), or the master's current month when [month] is nil.
    func month(_ month: String?) async throws -> ExpenseMonth
    /// Creates ([id] nil) or edits an expense; editing a monthly one changes every month.
    func save(id: UUID?, _ input: ExpenseInput) async throws
    /// "Больше не повторять": the current month keeps its occurrence, later months get none.
    func stop(_ id: UUID) async throws
    func delete(_ id: UUID) async throws
}

final class BackendExpensesRepository: ExpensesRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func month(_ month: String?) async throws -> ExpenseMonth {
        try await requests.read(month.map { "expenses?month=\($0)" } ?? "expenses")
    }

    func save(id: UUID?, _ input: ExpenseInput) async throws {
        if let id {
            let _: SavedExpense = try await backend.send("expenses/\(id.uuidString)", method: "PUT", body: input)
        } else {
            let _: SavedExpense = try await backend.send("expenses", method: "POST", body: input)
        }
    }

    func stop(_ id: UUID) async throws {
        let _: SavedExpense = try await backend.send("expenses/\(id.uuidString)/stop", method: "PUT", body: [String: String]())
    }

    func delete(_ id: UUID) async throws {
        try await backend.delete("expenses/\(id.uuidString)")
    }
}
