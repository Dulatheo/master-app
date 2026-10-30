import Foundation

/// The booking requests that wait for the master: the list Home shows, the confirm save, and the
/// feed calls of the Notifications screen. The bookings themselves stay in AppState until
/// BookingsStore (module 6), so the store reaches them through closures.
/// AppState owns this store because its refreshes re-read the requests after a save.
@MainActor
final class BookingRequestsStore: ObservableObject {
    /// Waiting requests for Home, earliest start first.
    @Published private(set) var incomingRequests: [Booking] = []
    /// What the preview Notifications list shows as the request card.
    @Published private(set) var hasPendingRequest: Bool
    @Published private(set) var notificationsRead = false

    /// False in previews and the mock session: there is nothing to fetch.
    let isRemote: Bool
    private let repository: NotificationsRepository
    private unowned let requests: RequestCoordinator
    private let onRequests: ([BackendEvent]) -> Void
    private let onConfirmed: (UUID) -> Void
    private let hasPendingBookings: () -> Bool
    private var loadTask: Task<Void, Never>?
    private var generation = 0

    /// [onRequests] puts a response into the shared booking list: pending bookings that are gone leave it,
    /// every item is stored. [onConfirmed] clears a booking's pending flag; [hasPendingBookings] reads the list.
    /// TODO(arch): these move to BookingsStore (module 6).
    init(repository: NotificationsRepository, requests: RequestCoordinator, isRemote: Bool,
         onRequests: @escaping ([BackendEvent]) -> Void, onConfirmed: @escaping (UUID) -> Void, hasPendingBookings: @escaping () -> Bool) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.onRequests = onRequests
        self.onConfirmed = onConfirmed
        self.hasPendingBookings = hasPendingBookings
        hasPendingRequest = !isRemote
    }

    // MARK: Reads

    /// Home asks for waiting requests on their own, so opening the tab does not reload the whole snapshot.
    /// A load that is already running is joined. A response made stale by a decision is dropped.
    func load() async {
        guard isRemote else { return }
        if let loadTask { return await loadTask.value }
        let token = generation
        let task = Task { await self.fetch(token) }
        loadTask = task
        defer { loadTask = nil }
        await task.value
    }

    private func fetch(_ token: Int) async {
        do {
            let items = try await repository.pendingRequests()
            apply(items, ifCurrent: token)
        } catch is CancellationError {
        } catch {
            requests.report(error)
        }
    }

    // MARK: Saves

    /// Confirms a request from Home. The Notifications feed decides through `decide` instead.
    func confirm(_ id: UUID) async -> Bool {
        guard isRemote else { return false }
        return await requests.write {
            try await repository.confirm(id)
            onConfirmed(id)
            generation += 1
            incomingRequests.removeAll { $0.id == id }
            hasPendingRequest = hasPendingBookings()
            SuccessBanner.show(L("banner.requestConfirmed"))
            await requests.refreshAfterSave()
        }
    }

    // MARK: Notifications feed
    // Sent straight to the backend: no busy lock, no stale-read rule, no shared error.

    func feed(filter: String, cursor: String?) async throws -> NotificationPage {
        try await repository.feed(filter: filter, cursor: cursor)
    }

    func decide(_ id: UUID, confirm: Bool) async throws {
        try await repository.decide(id, confirm: confirm)
    }

    /// The preview request card goes away.
    func dismissPreviewRequest() {
        hasPendingRequest = false
    }

    // MARK: Updates from AppState
    // TODO(arch): AppState calls these until Session and BookingsStore leave it (modules 6 and 8).

    /// The generation to hand to `apply` with a response read by the workspace refresh.
    func beginRefresh() -> Int { generation }

    /// Stores a response unless a decision or a newer load made it stale.
    func apply(_ items: [BackendEvent], ifCurrent token: Int) {
        guard token == generation else { return }
        onRequests(items)
        incomingRequests = items.filter { $0.kind == "booking" && $0.status == "pending" }.map { Booking(event: $0) }.sorted { $0.start < $1.start }
        hasPendingRequest = !incomingRequests.isEmpty
    }

    /// A request was declined or cancelled; [hasPending] is whether any pending booking is left.
    func removeAfterDecision(_ id: UUID, hasPending: Bool) {
        generation += 1
        incomingRequests.removeAll { $0.id == id }
        hasPendingRequest = hasPending
    }

    /// Sign-out empties the list; a running load and the generation stay as they were.
    func reset() {
        incomingRequests = []
        notificationsRead = false
        hasPendingRequest = !isRemote
    }
}
