import Combine
import Foundation

/// Host-side checks of BookingRequestsStore and NotificationsViewModel in the mock session: the
/// preview request card, sign-out, and that the feed does nothing without a server. Request
/// coordination (paths, bodies, stale reads, errors, the feed's own rules) is pinned through the
/// real BackendClient in BackendTransportTests.
@main
struct NotificationsStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private final class RefreshCounter {
        var count = 0
    }

    @MainActor
    private final class MemorySession: SessionStore {
        var value: StoredSession?
        func read() throws -> StoredSession? { value }
        func write(_ session: StoredSession) throws { value = session }
        func clear() throws { value = nil }
    }

    @MainActor
    static func main() async throws {
        let state = AppDependencies()
        let store = state.bookingRequestsStore

        // The mock session starts with the preview request card and nothing to fetch.
        check(!store.isRemote && store.hasPendingRequest && store.incomingRequests.isEmpty && !store.notificationsRead, "The mock session starts with the preview request card")
        await store.load()
        check(store.incomingRequests.isEmpty && store.hasPendingRequest && state.session.lastError == nil, "The mock session loads no requests")
        let confirmed = await store.confirm(UUID())
        check(!confirmed && !state.session.isBusy && state.session.lastError == nil, "The mock session confirms nothing and takes no busy lock")

        // The preview card goes away, and sign-out brings it back.
        store.dismissPreviewRequest()
        check(!store.hasPendingRequest, "Dismissing hides the preview request card")
        store.reset()
        check(store.hasPendingRequest && store.incomingRequests.isEmpty && !store.notificationsRead, "Reset restores the preview request card")
        store.dismissPreviewRequest()
        state.session.logOut()
        check(store.hasPendingRequest, "Sign-out restores the preview request card")

        // A real session starts without the card.
        let real = AppDependencies(backend: BackendClient(baseURL: URL(string: "http://127.0.0.1:1/v1"), store: MemorySession()))
        check(real.bookingRequestsStore.isRemote && !real.bookingRequestsStore.hasPendingRequest, "A real session starts without the preview card")

        // Without a server the feed does nothing: no state moves, nothing is refreshed.
        let refreshed = RefreshCounter()
        let viewModel = NotificationsViewModel(store: store, settings: state.bookingSettingsStore, refreshWorkspace: { refreshed.count += 1 })
        check(!viewModel.isRemote && viewModel.items.isEmpty, "The mock session has no feed")
        await viewModel.reload()
        await viewModel.loadMore()
        await viewModel.appear()
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let text = try decoder.singleValueContainer().decode(String.self)
            guard let date = BackendDate.parse(text) else { throw BackendError.invalidResponse }
            return date
        }
        let start = BackendDate.string(Date().addingTimeInterval(86_400))
        let json = """
        {"id":"\(UUID().uuidString)","kind":"booking_request","createdAt":"\(BackendDate.string(Date()))",
         "event":{"id":"\(UUID().uuidString)","kind":"booking","clientName":"Client","clientPhone":"+77000000003","start":"\(start)","end":"\(start)",
                  "services":[],"note":"","remindClient":false,"status":"pending"}}
        """
        let item = try decoder.decode(BackendNotification.self, from: Data(json.utf8))
        await viewModel.decide(item, confirm: true)
        check(viewModel.items.isEmpty && viewModel.loadedFilter == nil && viewModel.nextCursor == nil && viewModel.loadError == nil
              && !viewModel.loading && !viewModel.loadingMore && !viewModel.acting && viewModel.pendingCount == 0 && viewModel.unreadCount == 0,
              "Reload, next page and decide change nothing in the mock session")
        check(refreshed.count == 0 && state.session.lastError == nil && !state.session.isBusy, "The mock session refreshes nothing and sets no error")

        // The filter names the feed request.
        check(viewModel.apiFilter == "all" && viewModel.selectedFilter == nil, "The feed starts on all notifications")
        viewModel.select(.requests)
        check(viewModel.apiFilter == "requests", "The requests chip asks for requests")
        viewModel.select(.cancellations)
        check(viewModel.apiFilter == "cancellations", "The cancellations chip asks for cancellations")
        viewModel.select(nil)
        check(viewModel.apiFilter == "all", "Clearing the chip asks for everything again")

        // The ViewModel reads the stores and redraws with them.
        let fresh = AppDependencies()
        let observed = NotificationsViewModel(store: fresh.bookingRequestsStore, settings: fresh.bookingSettingsStore, refreshWorkspace: {})
        check(!observed.autoConfirm && observed.hasPendingRequest && !observed.notificationsRead, "The ViewModel reads the requests store and the page")
        var changes = 0
        let subscription = observed.objectWillChange.sink { _ in changes += 1 }
        fresh.bookingRequestsStore.dismissPreviewRequest()
        check(changes == 1 && !observed.hasPendingRequest, "A requests store change redraws the ViewModel's views")
        fresh.bookingSettingsStore.apply(BackendBookingPage(slug: "m-test", enabled: true, autoConfirm: true, clientsOnly: nil))
        check(changes == 2 && observed.autoConfirm, "A booking page change redraws the ViewModel's views")
        subscription.cancel()
        observed.dismissPreviewRequest()
        print("Notifications store and ViewModel in the mock session passed")
    }
}
