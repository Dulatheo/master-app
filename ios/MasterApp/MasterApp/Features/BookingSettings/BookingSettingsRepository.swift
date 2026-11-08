import Foundation

/// The online booking page and the master's custom services in feature terms.
/// Callers wrap writes in `RequestCoordinator.write`.
@MainActor
protocol BookingSettingsRepository: AnyObject {
    /// The booking page (nil until the master has one) and the month's finished-visit count.
    func page() async throws -> BookingPageView
    /// Saves one setting ("enabled", "autoConfirm" or "clientsOnly"); returns the whole page.
    func updatePage(field: String, value: Bool) async throws -> BackendBookingPage
    func customServices() async throws -> [BackendCustomService]
    /// Adds a service; a name the master already has comes back as the existing entry.
    func createCustomService(name: String) async throws -> BackendCustomService
    /// An entry already removed on another device counts as deleted.
    func deleteCustomService(id: UUID) async throws
    /// The address clients open, or nil when there is none to build.
    func publicURL(slug: String) -> URL?
}

final class BackendBookingSettingsRepository: BookingSettingsRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator
    private let bookingOrigin: URL?

    init(backend: BackendClient, requests: RequestCoordinator, bookingOrigin: URL? = BackendConfiguration.bookingURL) {
        self.backend = backend
        self.requests = requests
        self.bookingOrigin = bookingOrigin
    }

    func page() async throws -> BookingPageView {
        try await requests.read("booking-page")
    }

    func updatePage(field: String, value: Bool) async throws -> BackendBookingPage {
        try await backend.send("booking-page", method: "PUT", body: [field: value])
    }

    func customServices() async throws -> [BackendCustomService] {
        let page: CustomServicePage = try await requests.read("custom-services")
        return page.items
    }

    func createCustomService(name: String) async throws -> BackendCustomService {
        try await backend.create("custom-services", body: ["name": name])
    }

    func deleteCustomService(id: UUID) async throws {
        do { try await backend.delete("custom-services/\(id.uuidString.lowercased())") }
        catch BackendError.server(404, _) { /* Already removed on another device. */ }
    }

    func publicURL(slug: String) -> URL? {
        if let bookingOrigin { return bookingOrigin.appendingPathComponent("book").appendingPathComponent(slug) }
        guard let base = backend.baseURL else { return nil }
        return base.deletingLastPathComponent().appendingPathComponent("book").appendingPathComponent(slug)
    }
}
