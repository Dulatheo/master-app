import Foundation

/// Host-side checks of ClientsStore and the Clients ViewModels over an in-memory repository.
@main
struct ClientsViewModelTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() async {
        let repository = FakeClientsRepository()
        let requests = AppDependencies()
        let store = ClientsStore(repository: repository, requests: requests.session, isRemote: true)
        await store.load()
        check(store.isLoaded && !store.isLoading && store.clients.count == 4, "The roster loads from the repository")

        // List: filters, search and counts.
        let list = ClientsListViewModel(store: store)
        check(list.filteredClients.map(\.name) == ["Aigerim Bekova", "Dana Sultan", "Mira Ten"], "All hides blocked clients")
        list.filter = .group(.new)
        check(list.filteredClients.map(\.name) == ["Aigerim Bekova"], "A group shows only its clients")
        list.filter = .blocked
        check(list.filteredClients.map(\.name) == ["Blocked Person"], "Blocked shows only blocked clients")
        check(list.count(.all) == 3 && list.count(.group(.regular)) == 1 && list.count(.blocked) == 1, "Counts fall back to the roster")
        list.filter = .all
        list.searchText = "701"
        check(list.filteredClients.map(\.name) == ["Dana Sultan"], "Search matches phone digits")
        list.searchText = "mira"
        check(list.filteredClients.map(\.name) == ["Mira Ten"], "Search matches names, ignoring case")
        list.searchText = "a701"
        check(list.filteredClients.isEmpty, "Letters with digits never match a phone")
        list.filter = .blocked
        list.showAll()
        check(list.filter == .all && list.searchText.isEmpty, "Showing all clears the filter and search")
        check(list.meta(store.clients[2]) == L("clients.noVisitsYet"), "A client without visits says so")

        repository.counts = ClientGroupCounts(all: 40, new: 5, regular: 20, lapsed: 15, blocked: 2)
        await store.load()
        check(list.count(.all) == 40 && list.count(.group(.new)) == 5 && list.count(.blocked) == 2, "Server counts win over local ones")

        // Saves: only confirmed writes change the roster.
        repository.fails = true
        check(!(await store.create(id: UUID(), name: "Failed", phone: "+77000000009", note: "")), "A failed save reports failure")
        check(store.clients.count == 4, "A failed save does not enter the roster")
        repository.fails = false
        let newID = UUID()
        check(await store.create(id: newID, name: "New Client", phone: "+77000000008", note: ""), "A confirmed save succeeds")
        check(store.clients.first?.id == newID && store.clients.count == 5, "The created client is shown first")
        store.insert(store.clients[0])
        check(store.clients.count == 5, "Inserting a known client does not duplicate it")

        // Detail: the card follows the roster row and its own client only.
        let aigerim = store.clients.first { $0.name == "Aigerim Bekova" }!
        let detail = ClientDetailViewModel(client: aigerim, store: store, bookings: requests.bookingsStore)
        check(detail.card == nil, "No card before it loads")
        await detail.loadCard()
        check(detail.card?.client.id == aigerim.id && detail.note == "Prefers mornings", "The card and its note load")
        let discount = ClientDiscount(kind: "percent", value: 10, note: "")
        check(await detail.saveDiscount(discount), "The discount saves")
        check(detail.client.discount == discount && detail.card?.client.discount == discount, "The discount shows on the row and the card")
        check(await detail.saveDetails(name: "  Aigerim B.  ", phone: "8 700 000 00 01", note: " New note "), "Details save")
        check(repository.lastUpdate == ["Aigerim B.", "+77000000001", "New note"], "Details are trimmed and the phone is canonical")
        check(detail.client.name == "Aigerim B.", "The detail shows the saved row")
        let other = ClientDetailViewModel(client: store.clients.first { $0.name == "Mira Ten" }!, store: store, bookings: requests.bookingsStore)
        check(other.card == nil, "Another client's card is not shown")

        // Groups: a draft previews, saving adopts it.
        let groups = ClientGroupsViewModel(store: store)
        check(groups.value == .defaults, "Without a draft the saved thresholds show")
        groups.draft = ClientGroupSettings(newDays: 14, regularVisits: 4, regularDays: 60, lapsedDays: 45)
        check(await groups.save(), "Thresholds save")
        check(groups.draft == nil && store.groups.newDays == 14 && groups.value.newDays == 14, "The saved thresholds replace the draft")

        // Stale answers: a slower, older read never replaces a newer one.
        repository.delays = [200_000_000, 0]
        let slowRoster = Task { await store.load() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        repository.add(ClientListItem(id: UUID(), name: "Late Arrival", phone: "+77000000010", note: ""))
        await store.load()
        await slowRoster.value
        check(store.clients.contains { $0.name == "Late Arrival" }, "An older roster does not replace a newer one")

        repository.delays = [200_000_000]
        let beforeSave = Task { await store.load() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        repository.add(ClientListItem(id: UUID(), name: "Saved Meanwhile", phone: "+77000000011", note: ""))
        check(await store.saveGroups(store.groups), "Thresholds save during a load")
        await beforeSave.value
        check(store.clients.contains { $0.name == "Saved Meanwhile" } && !store.isLoading, "A roster read before a save does not replace the one the save read")

        repository.delays = [200_000_000]
        let signedOut = Task { await store.load() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        store.reset()
        await signedOut.value
        check(store.clients.isEmpty && !store.isLoaded, "A roster that arrives after sign-out is dropped")
        await store.load()

        let mira = store.clients.first { $0.name == "Mira Ten" }!
        repository.delays = [200_000_000, 0]
        let slowCard = Task { await store.loadCard(aigerim.id) }
        try? await Task.sleep(nanoseconds: 20_000_000)
        await store.loadCard(mira.id)
        await slowCard.value
        check(store.card?.client.id == mira.id, "An older client's card does not replace the open one")

        let preview = ClientGroupsViewModel(store: store)
        preview.draft = ClientGroupSettings(newDays: 20, regularVisits: 4, regularDays: 60, lapsedDays: 45)
        repository.delays = [300_000_000, 0]
        let slowPreview = Task { await preview.previewDraft() }
        try? await Task.sleep(nanoseconds: 20_000_000)
        preview.draft = ClientGroupSettings(newDays: 21, regularVisits: 4, regularDays: 60, lapsedDays: 45)
        await preview.previewDraft()
        await slowPreview.value
        check(preview.counts?.new == 21, "An older draft's counts do not replace the current draft's")

        // Mock session: duplicates are rejected, sign-out restores the seed.
        let mockStore = ClientsStore(repository: MockClientsRepository(), requests: requests.session, isRemote: false, seed: ClientMocks.all)
        let existing = ClientMocks.all[0]
        check(!(await mockStore.create(id: UUID(), name: "Copy", phone: existing.phone, note: "")), "The mock rejects a duplicate phone")
        check(await mockStore.create(id: UUID(), name: "Mock New", phone: "+77000000077", note: ""), "The mock creates a client")
        check(mockStore.clients.count == ClientMocks.all.count + 1, "The mock client joins the roster")
        mockStore.reset()
        check(mockStore.clients.count == ClientMocks.all.count && !mockStore.isLoaded, "Sign-out restores the seeded roster")

        print("Clients: roster, filters, counts, saves, card, discount, groups and stale answers passed")
    }
}

/// Answers like the server, and can fail every save.
@MainActor
private final class FakeClientsRepository: ClientsRepository {
    struct Failure: Error {}
    var fails = false
    var counts: ClientGroupCounts?
    var lastUpdate: [String] = []
    /// Each read takes the next delay, so a test can make an earlier read answer last.
    var delays: [UInt64] = []
    private var settings = ClientGroupSettings.defaults
    private var items: [ClientListItem] = [
        ClientListItem(id: UUID(), name: "Aigerim Bekova", phone: "+77000000001", note: "Prefers mornings", visitCount: 1,
                       firstVisitAt: Date(), lastVisitAt: Date(), group: .new),
        ClientListItem(id: UUID(), name: "Dana Sultan", phone: "+77010000002", note: "", visitCount: 4,
                       firstVisitAt: Date(), lastVisitAt: Date(), group: .regular),
        ClientListItem(id: UUID(), name: "Mira Ten", phone: "+77000000003", note: "", visitCount: 0),
        ClientListItem(id: UUID(), name: "Blocked Person", phone: "+77000000004", note: "", blocked: true),
    ]

    func add(_ item: ClientListItem) { items.insert(item, at: 0) }

    private func answer<T>(_ value: T) async -> T {
        let delay = delays.isEmpty ? 0 : delays.removeFirst()
        if delay > 0 { try? await Task.sleep(nanoseconds: delay) }
        return value
    }

    func roster(duringSave: Bool) async throws -> ClientRoster {
        await answer(ClientRoster(clients: items.map { $0.client() }, groups: settings, counts: counts))
    }

    func card(_ id: UUID, duringSave: Bool) async throws -> ClientCardPage {
        let item = items.first { $0.id == id }!
        return await answer(ClientCardPage(client: item, stats: .init(visitCount: item.visitCount ?? 0, totalMinor: 0, averageMinor: 0), next: nil))
    }

    /// A preview's "new" count echoes its newDays, so a test can tell which draft answered.
    func groups(preview: ClientGroupSettings?) async throws -> ClientGroupsPage {
        await answer(ClientGroupsPage(settings: preview ?? settings, defaults: .defaults,
                                      counts: ClientGroupCounts(all: 3, new: preview?.newDays ?? 1, regular: 1, lapsed: 0, blocked: 1)))
    }

    func saveGroups(_ settings: ClientGroupSettings) async throws -> ClientGroupSettings {
        if fails { throw Failure() }
        self.settings = settings
        return settings
    }

    func create(id: UUID, name: String, phone: String, note: String) async throws -> Client {
        if fails { throw Failure() }
        let item = ClientListItem(id: id, name: name, phone: phone, note: note)
        items.insert(item, at: 0)
        return item.client()
    }

    func update(_ id: UUID, name: String, phone: String, note: String) async throws {
        if fails { throw Failure() }
        lastUpdate = [name, phone, note]
        let index = items.firstIndex { $0.id == id }!
        items[index].name = name
        items[index].phone = phone
        items[index].note = note
    }

    func setBlocked(_ id: UUID, _ blocked: Bool) async throws {
        if fails { throw Failure() }
        items[items.firstIndex { $0.id == id }!].blocked = blocked
    }
    func delete(_ id: UUID) async throws {
        if fails { throw Failure() }
        items.removeAll { $0.id == id }
    }

    func setDiscount(_ id: UUID, _ discount: ClientDiscount?) async throws {
        if fails { throw Failure() }
        items[items.firstIndex { $0.id == id }!].discount = discount
    }
}
