import Foundation

/// Booking settings for previews and the mock session. It keeps no data of its own: the store's
/// lists are the only copy, so copying them between states and clearing them on sign-out stay
/// in step with the duplicate check. The store skips the reads and the page writes when it is
/// not remote.
final class MockBookingSettingsRepository: BookingSettingsRepository {
    func page() async throws -> BookingPageView {
        BookingPageView(bookingPage: nil, monthDone: 0)
    }

    func updatePage(field: String, value: Bool) async throws -> BackendBookingPage {
        BackendBookingPage(slug: "", enabled: false, autoConfirm: nil, clientsOnly: nil)
    }

    func customServices() async throws -> [BackendCustomService] { [] }

    func createCustomService(name: String) async throws -> BackendCustomService {
        BackendCustomService(id: UUID(), name: name)
    }

    func deleteCustomService(id: UUID) async throws {}

    func publicURL(slug: String) -> URL? { nil }
}
