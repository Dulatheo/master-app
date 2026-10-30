import Foundation

/// For previews and the mock session: nothing is fetched or saved; the store changes its own list.
final class MockBookingsRepository: BookingsRepository {
    func cancel(_ id: UUID) async throws {}

    func restore(_ id: UUID) async throws {}

    func setNoShow(_ id: UUID, _ noShow: Bool) async throws {}

    func saveNote(_ id: UUID, _ note: String) async throws {}

    func clientVisits(_ clientID: UUID) async throws -> [BackendEvent] { [] }
}
