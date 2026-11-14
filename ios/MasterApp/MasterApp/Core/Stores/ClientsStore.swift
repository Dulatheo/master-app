import Foundation

/// The master's clients, shared by the Clients tab, the client picker and booking:
/// the roster with its groups, the open client card, and every client save.
@MainActor
final class ClientsStore: ObservableObject {
    @Published private(set) var clients: [Client]
    /// The master's group thresholds and the chip counts that came with the roster.
    @Published private(set) var groups = ClientGroupSettings.defaults
    @Published private(set) var groupCounts: ClientGroupCounts?
    /// The open client card's totals; nil until it arrives.
    @Published private(set) var card: ClientCardPage?
    /// True only until the first roster arrives. A later refresh keeps the rows.
    @Published private(set) var isLoading = false
    private(set) var isLoaded = false

    /// False in previews and the mock session: there is nothing to fetch.
    let isRemote: Bool
    private let repository: ClientsRepository
    private unowned let requests: RequestCoordinator
    /// The mock session's seeded rows, restored on sign-out.
    private let seed: [Client]
    /// Bumped by every roster or card read and by sign-out; an answer from an older one is dropped.
    private var rosterGeneration = 0
    private var cardGeneration = 0

    init(repository: ClientsRepository, requests: RequestCoordinator, isRemote: Bool, seed: [Client] = []) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.seed = seed
        clients = seed
    }

    func client(withPhoneDigits digits: String) -> Client? {
        clients.first { Client.phoneDigits($0.phone) == digits }
    }

    /// The client's permanent note ("О клиенте") for a booking, matched by phone.
    func clientNote(for booking: Booking) -> String? {
        let digits = Client.phoneDigits(booking.clientPhone)
        let note = client(withPhoneDigits: digits)?.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return note?.isEmpty == false ? note : nil
    }

    // MARK: Reads

    func load() async {
        guard isRemote else { return }
        rosterGeneration += 1
        let generation = rosterGeneration
        if !isLoaded { isLoading = true }
        defer { if generation == rosterGeneration { isLoading = false } }
        do {
            let roster = try await repository.roster(duringSave: false)
            guard generation == rosterGeneration else { return }
            set(roster)
            isLoaded = true
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    func loadCard(_ id: UUID) async {
        guard isRemote else { return }
        cardGeneration += 1
        let generation = cardGeneration
        if card?.client.id != id { card = nil }
        do {
            let page = try await repository.card(id, duringSave: false)
            guard generation == cardGeneration else { return }
            card = page
            replace(page.client.client())
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    /// Thresholds plus counts; a draft previews the counts without saving.
    func loadGroups(preview draft: ClientGroupSettings? = nil) async throws -> ClientGroupsPage {
        let page = try await repository.groups(preview: draft)
        if draft == nil { groups = page.settings }
        return page
    }

    // MARK: Saves

    /// The new row enters the roster only after the server confirms it.
    func create(id: UUID, name: String, phone: String, note: String) async -> Bool {
        await requests.write {
            let client = try await repository.create(id: id, name: name, phone: phone, note: note)
            insert(client)
            await requests.refreshAfterSave()
        }
    }

    /// Saves a client's name, phone and note, then re-reads the card.
    func update(_ client: Client, name: String, phone: String, note: String) async -> Bool {
        await requests.write {
            try await repository.update(client.id, name: name, phone: phone, note: note)
            let page = try await repository.card(client.id, duringSave: true)
            cardGeneration += 1
            card = page
            replace(page.client.client())
        }
    }

    func setBlocked(_ client: Client, _ blocked: Bool) async -> Bool {
        await requests.write {
            try await repository.setBlocked(client.id, blocked)
            await requests.refreshAfterSave()
        }
    }

    /// Removes the client from the roster once the server has deleted them.
    func delete(_ client: Client) async -> Bool {
        await requests.write {
            try await repository.delete(client.id)
            clients.removeAll { $0.id == client.id }
            if card?.client.id == client.id { cardGeneration += 1; card = nil }
            await requests.refreshAfterSave()
        }
    }

    /// Sets or removes (nil) the personal discount; existing bookings keep theirs.
    func setDiscount(_ client: Client, _ discount: ClientDiscount?) async -> Bool {
        await requests.write {
            try await repository.setDiscount(client.id, discount)
            if let index = clients.firstIndex(where: { $0.id == client.id }) { clients[index].discount = discount }
            if card?.client.id == client.id { card?.client.discount = discount }
        }
    }

    /// Saves the thresholds; the roster is re-read so its groups follow.
    func saveGroups(_ settings: ClientGroupSettings) async -> Bool {
        await requests.write {
            groups = try await repository.saveGroups(settings)
            if isLoaded { apply(try await repository.roster(duringSave: true)) }
        }
    }

    /// A client created by a booking joins the roster.
    func insert(_ client: Client) {
        if !clients.contains(where: { $0.id == client.id }) { clients.insert(client, at: 0) }
    }

    // MARK: Updates from the session

    /// A roster read by a save replaces the roster and wins over reads still in flight.
    func apply(_ roster: ClientRoster) {
        rosterGeneration += 1
        isLoading = false
        set(roster)
    }

    /// The full workspace snapshot replaces the roster.
    func replaceAll(_ clients: [Client]) {
        rosterGeneration += 1
        isLoading = false
        self.clients = clients
    }

    private func set(_ roster: ClientRoster) {
        clients = roster.clients
        if let groups = roster.groups { self.groups = groups }
        groupCounts = roster.counts
    }

    func reset() {
        rosterGeneration += 1
        cardGeneration += 1
        clients = seed
        card = nil
        isLoaded = false
        isLoading = false
    }

    private func replace(_ client: Client) {
        if let index = clients.firstIndex(where: { $0.id == client.id }) { clients[index] = client }
    }
}
