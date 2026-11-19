import Foundation

/// The "Message me" button in the clients' WhatsApp reminders (`GET/PUT /v1/client-contact`).
/// Android has the same (`ClientContactScreen.kt`).
struct ClientContact: Codable, Equatable {
    var enabled: Bool
    /// "+7…": the number clients write to. Before the first save, the sign-in number.
    var phone: String
}

@MainActor
protocol ClientContactRepository: AnyObject {
    func load() async throws -> ClientContact
    /// Callers wrap it in `RequestCoordinator.write`.
    func save(_ contact: ClientContact) async throws -> ClientContact
}

final class BackendClientContactRepository: ClientContactRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func load() async throws -> ClientContact { try await requests.read("client-contact") }

    func save(_ contact: ClientContact) async throws -> ClientContact {
        try await backend.send("client-contact", method: "PUT", body: contact)
    }
}

/// Previews and the local session: nothing leaves the device.
final class MockClientContactRepository: ClientContactRepository {
    private var stored = ClientContact(enabled: false, phone: "+77000000000")
    func load() async throws -> ClientContact { stored }
    func save(_ contact: ClientContact) async throws -> ClientContact { stored = contact; return contact }
}
