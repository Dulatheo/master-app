import Combine
import Foundation

/// The Notifications screen: the feed of the clients' requests and cancellations, loaded a page at a
/// time, and the decisions on requests. Without a server (previews, the mock session) it does nothing;
/// the View then shows its sample rows.
@MainActor
final class NotificationsViewModel: ObservableObject {
    private let store: BookingRequestsStore
    private let settings: BookingSettingsStore
    private let refreshWorkspace: () async -> Void
    private var storeChanges: AnyCancellable?
    private var settingsChanges: AnyCancellable?
    private var generation = 0

    @Published private(set) var selectedFilter: NotificationFilter?
    @Published private(set) var items: [BackendNotification] = []
    @Published private(set) var nextCursor: String?
    @Published private(set) var unreadCount = 0
    @Published private(set) var pendingCount = 0
    @Published private(set) var loadedFilter: String?
    @Published private(set) var loadError: String?
    @Published private(set) var loading = false
    @Published private(set) var loadingMore = false
    @Published private(set) var acting = false

    /// [refreshWorkspace] re-reads the workspace after a decision.
    /// TODO(arch): comes from Session once it leaves AppState (module 8).
    init(store: BookingRequestsStore, settings: BookingSettingsStore, refreshWorkspace: @escaping () async -> Void) {
        self.store = store
        self.settings = settings
        self.refreshWorkspace = refreshWorkspace
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        settingsChanges = settings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var isRemote: Bool { store.isRemote }
    var hasPendingRequest: Bool { store.hasPendingRequest }
    var notificationsRead: Bool { store.notificationsRead }

    /// With automatic confirmation there is nothing to decide, and requests read as bookings.
    var autoConfirm: Bool { settings.bookingPage?.autoConfirm == true }

    var apiFilter: String {
        switch selectedFilter {
        case .requests: return "requests"
        case .cancellations: return "cancellations"
        case nil: return "all"
        }
    }

    func select(_ filter: NotificationFilter?) { selectedFilter = filter }

    /// The preview request card goes away.
    func dismissPreviewRequest() { store.dismissPreviewRequest() }

    // MARK: Reads

    /// The page decides how requests read (`autoConfirm`), so it is loaded before the feed.
    func appear() async {
        await settings.loadPage()
        await reload()
    }

    /// Loads the first page. A response older than the latest reload is dropped.
    func reload() async {
        guard isRemote else { return }
        let filter = apiFilter
        generation += 1
        let token = generation
        if loadedFilter != filter {
            items = []
            nextCursor = nil
        }
        loading = true
        defer { if token == generation { loading = false } }
        do {
            let page = try await store.feed(filter: filter, cursor: nil)
            guard token == generation else { return }
            items = page.items
            nextCursor = page.nextCursor
            unreadCount = page.unreadCount
            pendingCount = page.pendingCount
            loadedFilter = filter
            loadError = nil
        } catch {
            guard token == generation else { return }
            loadError = error.localizedDescription
            loadedFilter = filter
        }
    }

    func loadMore() async {
        guard isRemote, let cursor = nextCursor, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let token = generation
        let filter = apiFilter
        do {
            let page = try await store.feed(filter: filter, cursor: cursor)
            guard token == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            nextCursor = page.nextCursor
            unreadCount = page.unreadCount
            pendingCount = page.pendingCount
        } catch {
            guard token == generation else { return }
            loadError = error.localizedDescription
        }
    }

    // MARK: Decisions

    /// Confirms or declines a request. The card changes at once; a failure reloads the feed.
    /// This path takes no busy lock and sets no shared error, as before the split.
    func decide(_ item: BackendNotification, confirm: Bool) async {
        guard isRemote, !acting else { return }
        acting = true
        defer { acting = false }
        let wasPending = item.event.status == "pending"
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].event.status = confirm ? "scheduled" : "cancelled"
            if wasPending { pendingCount = max(0, pendingCount - 1) }
        }
        do {
            try await store.decide(item.event.id, confirm: confirm)
            let name = item.event.clientName ?? ""
            if confirm {
                SuccessBanner.show(L("notifications.confirmedToast").replacingOccurrences(of: "%@", with: name))
            } else {
                SuccessBanner.show(L("notifications.declinedToast"))
            }
            await refreshWorkspace()
        } catch {
            loadError = error.localizedDescription
            await reload()
        }
    }
}
