import Foundation

/// For previews and the mock session: nothing is fetched or saved; the store changes its own list.
final class MockBookingsRepository: BookingsRepository {
    /// The mock session creates bookings locally and never asks the repository.
    func create(_ request: CreateBookingsRequest) async throws -> [UUID] { request.starts.map { _ in UUID() } }

    func cancel(_ id: UUID) async throws {}

    func restore(_ id: UUID) async throws {}

    func setNoShow(_ id: UUID, _ noShow: Bool) async throws {}

    func saveNote(_ id: UUID, _ note: String) async throws {}

    func setAmount(_ id: UUID, _ amountMinor: Int?) async throws {}

    func clientVisits(_ clientID: UUID) async throws -> [BackendEvent] { [] }
}
