import Foundation

/// The master's clients with the group thresholds and chip counts sent alongside.
struct ClientRoster {
    var clients: [Client]
    var groups: ClientGroupSettings?
    var counts: ClientGroupCounts?
}

/// Client data in feature terms. Callers wrap writes in `RequestCoordinator.write`.
@MainActor
protocol ClientsRepository: AnyObject {
    /// `duringSave` reads inside a running save, straight from the server.
    func roster(duringSave: Bool) async throws -> ClientRoster
    /// The client card: contact, group, totals and the next visit.
    func card(_ id: UUID, duringSave: Bool) async throws -> ClientCardPage
    /// Thresholds plus counts; a draft previews the counts without saving.
    func groups(preview: ClientGroupSettings?) async throws -> ClientGroupsPage
    func saveGroups(_ settings: ClientGroupSettings) async throws -> ClientGroupSettings
    /// Creates a contact and returns the row to show in the roster.
    func create(id: UUID, name: String, phone: String, note: String) async throws -> Client
    func update(_ id: UUID, name: String, phone: String, note: String) async throws
    func setBlocked(_ id: UUID, _ blocked: Bool) async throws
    /// Deletes the client with their visit history; the server refuses while a visit is upcoming.
    func delete(_ id: UUID) async throws
    /// Sets or removes (nil) the personal discount; existing bookings keep theirs.
    func setDiscount(_ id: UUID, _ discount: ClientDiscount?) async throws
}

extension ClientRoster {
    init(_ page: ClientListPage) {
        self.init(clients: page.items.map { $0.client() }, groups: page.groups, counts: page.counts)
    }
}

final class BackendClientsRepository: ClientsRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    private func read<T: Decodable>(_ path: String, duringSave: Bool) async throws -> T {
        duringSave ? try await backend.get(path) : try await requests.read(path)
    }

    func roster(duringSave: Bool) async throws -> ClientRoster {
        ClientRoster(try await read("clients", duringSave: duringSave) as ClientListPage)
    }

    func card(_ id: UUID, duringSave: Bool) async throws -> ClientCardPage {
        try await read("clients/\(id.uuidString)", duringSave: duringSave)
    }

    func groups(preview draft: ClientGroupSettings?) async throws -> ClientGroupsPage {
        let query = draft.map { "?newDays=\($0.newDays)&regularVisits=\($0.regularVisits)&regularDays=\($0.regularDays)&lapsedDays=\($0.lapsedDays)" } ?? ""
        return try await requests.read("client-groups" + query)
    }

    func saveGroups(_ settings: ClientGroupSettings) async throws -> ClientGroupSettings {
        let page: ClientGroupsPage = try await backend.send("client-groups", method: "PUT", body: settings)
        return page.settings
    }

    func create(id: UUID, name: String, phone: String, note: String) async throws -> Client {
        let contact = BackendContact(id: id, name: name, phone: phone, note: note)
        let _: CreatedID = try await backend.create("clients", body: CreateContactRequest(client: contact))
        return contact.client()
    }

    func update(_ id: UUID, name: String, phone: String, note: String) async throws {
        let _: EmptyResponse = try await backend.send("clients/\(id.uuidString)", method: "PUT", body: ClientUpdate(name: name, phone: phone, note: note))
    }

    func setBlocked(_ id: UUID, _ blocked: Bool) async throws {
        let _: EmptyResponse = try await backend.send("clients/\(id.uuidString)/block", method: "PUT", body: ["blocked": blocked])
    }

    func delete(_ id: UUID) async throws {
        let _: EmptyResponse = try await backend.send("clients/\(id.uuidString)", method: "DELETE", body: [String: String]())
    }

    func setDiscount(_ id: UUID, _ discount: ClientDiscount?) async throws {
        if let discount {
            let _: EmptyResponse = try await backend.send("clients/\(id.uuidString)/discount", method: "PUT",
                body: ClientDiscount(kind: discount.kind, value: discount.value, note: discount.note ?? ""))
        } else {
            let _: EmptyResponse = try await backend.send("clients/\(id.uuidString)/discount", method: "DELETE", body: [String: String]())
        }
    }
}
