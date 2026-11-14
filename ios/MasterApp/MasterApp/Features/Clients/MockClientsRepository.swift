import Foundation

/// In-memory clients for previews and the mock session: writes change only this session.
final class MockClientsRepository: ClientsRepository {
    struct Rejected: LocalizedError {
        var errorDescription: String? { Strings.AddClient.checkDetails }
    }

    private var clients: [Client]
    private var settings = ClientGroupSettings.defaults

    init(clients: [Client] = ClientMocks.all) {
        self.clients = clients
    }

    func roster(duringSave: Bool) async throws -> ClientRoster {
        ClientRoster(clients: clients, groups: settings, counts: nil)
    }

    /// Previews have no card or live counts; callers ignore a cancelled read.
    func card(_ id: UUID, duringSave: Bool) async throws -> ClientCardPage {
        throw CancellationError()
    }

    func groups(preview: ClientGroupSettings?) async throws -> ClientGroupsPage {
        throw CancellationError()
    }

    func saveGroups(_ settings: ClientGroupSettings) async throws -> ClientGroupSettings {
        self.settings = settings
        return settings
    }

    /// Creates only a client; no appointment is added.
    func create(id: UUID, name: String, phone: String, note: String) async throws -> Client {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = Client.phoneDigits(phone)
        guard !name.isEmpty, (7...15).contains(digits.count), !phone.contains(where: \.isLetter),
              !clients.contains(where: { Client.phoneDigits($0.phone) == digits }) else { throw Rejected() }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = Client(
            name: name, phone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
            initials: name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
            segment: nil, visitCount: 0, lastVisit: Strings.AddClient.noVisits,
            totalSpent: "0 ₸", averageCheck: "—", upcomingVisit: nil,
            note: note.isEmpty ? nil : note, visitHistory: []
        )
        clients.insert(client, at: 0)
        return client
    }

    func update(_ id: UUID, name: String, phone: String, note: String) async throws {
        throw Rejected()
    }

    func setBlocked(_ id: UUID, _ blocked: Bool) async throws {
        throw Rejected()
    }

    func delete(_ id: UUID) async throws {
        throw Rejected()
    }

    func setDiscount(_ id: UUID, _ discount: ClientDiscount?) async throws {}
}
