import Foundation

/// Booking saves and the visit list of one client, in feature terms.
/// Callers wrap saves in `RequestCoordinator.write`.
@MainActor
protocol BookingsRepository: AnyObject {
    /// Creates the bookings of one request and returns their ids in the order of its starts.
    func create(_ request: CreateBookingsRequest) async throws -> [UUID]
    func cancel(_ id: UUID) async throws
    /// Brings back a cancelled booking if its time is still free.
    func restore(_ id: UUID) async throws
    /// Marks a finished visit as a no-show, or restores it as completed.
    func setNoShow(_ id: UUID, _ noShow: Bool) async throws
    /// Saves the master's note on one visit; an empty note removes it.
    func saveNote(_ id: UUID, _ note: String) async throws
    /// A client's visits. A read made stale by a save is retried; one made stale by a newer read or another session throws `CancellationError`.
    func clientVisits(_ clientID: UUID) async throws -> [BackendEvent]
}

final class BackendBookingsRepository: BookingsRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func create(_ request: CreateBookingsRequest) async throws -> [UUID] {
        let result: CreatedBookings = try await backend.create("bookings", body: request)
        return result.ids
    }

    func cancel(_ id: UUID) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/cancel", method: "PUT", body: [String: String]())
    }

    func restore(_ id: UUID) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/restore", method: "PUT", body: [String: String]())
    }

    func setNoShow(_ id: UUID, _ noShow: Bool) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/attendance", method: "PUT", body: ["noShow": noShow])
    }

    func saveNote(_ id: UUID, _ note: String) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/note", method: "PUT", body: ["note": note])
    }

    func clientVisits(_ clientID: UUID) async throws -> [BackendEvent] {
        let page: EventListPage = try await requests.read("clients/\(clientID.uuidString)/visits")
        return page.items
    }
}
