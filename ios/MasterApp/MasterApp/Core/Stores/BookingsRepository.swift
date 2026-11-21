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
    /// What a completed visit came to, in minor units; nil goes back to the services minus the discount.
    func setAmount(_ id: UUID, _ amountMinor: Int?) async throws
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

    func setAmount(_ id: UUID, _ amountMinor: Int?) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/amount", method: "PUT", body: VisitAmountBody(amountMinor: amountMinor))
    }

    func clientVisits(_ clientID: UUID) async throws -> [BackendEvent] {
        let page: EventListPage = try await requests.read("clients/\(clientID.uuidString)/visits")
        return page.items
    }
}

/// `{"amountMinor": null}` resets the amount, so the key is sent even when it is nil.
struct VisitAmountBody: Encodable {
    var amountMinor: Int?
    private enum CodingKeys: String, CodingKey { case amountMinor }
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(amountMinor, forKey: .amountMinor)
    }
}
