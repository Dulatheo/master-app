import Foundation

/// Promotion data in feature terms. Callers wrap writes in `RequestCoordinator.write`.
@MainActor
protocol PromotionsRepository: AnyObject {
    /// All promotions and the master's today ("YYYY-MM-DD"), which statuses are judged against.
    func list() async throws -> PromotionsPage
    /// Creates ([id] nil) or edits a promotion; existing bookings keep their discount.
    func save(id: UUID?, _ input: PromotionInput) async throws -> Promotion
    func stop(_ id: UUID) async throws -> Promotion
    func delete(_ id: UUID) async throws
}

final class BackendPromotionsRepository: PromotionsRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func list() async throws -> PromotionsPage {
        try await requests.read("promotions")
    }

    func save(id: UUID?, _ input: PromotionInput) async throws -> Promotion {
        if let id {
            return try await backend.send("promotions/\(id.uuidString)", method: "PUT", body: input)
        }
        return try await backend.send("promotions", method: "POST", body: input)
    }

    func stop(_ id: UUID) async throws -> Promotion {
        try await backend.send("promotions/\(id.uuidString)/stop", method: "PUT", body: [String: String]())
    }

    func delete(_ id: UUID) async throws {
        try await backend.delete("promotions/\(id.uuidString)")
    }
}
