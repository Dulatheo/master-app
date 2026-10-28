import Combine
import Foundation

/// What the chips filter by: everyone not blocked, one group, or the blocked clients.
enum ClientFilter: Hashable {
    case all, group(ClientSegment), blocked
}

/// The Clients tab: search and group filters over the shared roster, and each row's caption.
@MainActor
final class ClientsListViewModel: ObservableObject {
    @Published var filter: ClientFilter = .all
    @Published var searchText = ""
    let store: ClientsStore
    private var storeChanges: AnyCancellable?

    init(store: ClientsStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var isLoading: Bool { store.isLoading }
    var groups: ClientGroupSettings { store.groups }

    private var active: [Client] { store.clients.filter { !$0.blocked } }

    var filteredClients: [Client] {
        store.clients.filter { client in
            let inFilter: Bool
            switch filter {
            case .all: inFilter = !client.blocked
            case .group(let group): inFilter = !client.blocked && client.segment == group
            case .blocked: inFilter = client.blocked
            }
            return inFilter && client.matches(search: searchText)
        }
    }

    /// The server's counts when it sent them; otherwise counted here (previews).
    func count(_ filter: ClientFilter) -> Int {
        let counts = store.groupCounts
        switch filter {
        case .all: return counts?.all ?? active.count
        case .group(let group): return counts?.count(group) ?? active.filter { $0.segment == group }.count
        case .blocked: return counts?.blocked ?? store.clients.filter(\.blocked).count
        }
    }

    var showsNoClients: Bool {
        store.clients.isEmpty && filter == .all && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    func load() async { await store.load() }

    /// Keeps a newly added row visible even after a filtered search.
    func showAll() {
        searchText = ""
        filter = .all
    }

    /// "14 визитов · последний 21 авг", "1 визит · первый визит 1 сент", or the phone before any visit.
    func meta(_ client: Client) -> String {
        guard store.isRemote else { return "\(client.visitCount) \(Strings.Clients.visits) · \(client.lastVisit)" }
        guard client.visitCount > 0, let last = client.lastVisitAt else { return L("clients.noVisitsYet") }
        let visits = Plural.visits(client.visitCount)
        if client.visitCount == 1 { return String(format: L("clients.metaFirst"), visits, Self.shortDate(client.firstVisitAt ?? last)) }
        return String(format: L("clients.metaLast"), visits, Self.shortDate(last))
    }

    /// "21 авг": day and short month, without the period.
    static func shortDate(_ date: Date) -> String {
        let language = LocalizationManager.shared.currentLanguage
        let locale = language == .system ? Locale.current : Locale(identifier: language.rawValue)
        return date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.abbreviated)).replacingOccurrences(of: ".", with: "")
    }
}
