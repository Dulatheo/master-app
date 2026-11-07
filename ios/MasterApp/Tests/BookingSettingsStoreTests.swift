import Combine
import Foundation

/// Host-side checks of BookingSettingsStore in the mock session: the rules for custom services,
/// how the lists are copied and cleared, and the ViewModel over the store. Request coordination
/// (paths, bodies, stale reads, refresh failures) is pinned through the real BackendClient in
/// BackendTransportTests.
@main
struct BookingSettingsStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() async {
        let state = AppDependencies()
        let store = state.bookingSettingsStore

        // The mock session has no page to save or read.
        let enabled = await store.setEnabled(true)
        let autoConfirm = await store.setAutoConfirm(true)
        let clientsOnly = await store.setClientsOnly(true)
        check(!enabled && !autoConfirm && !clientsOnly && store.bookingPage == nil && store.bookingURL == nil, "The mock session saves no page")
        await store.loadPage()
        await store.loadCustomServices()
        check(store.bookingPage == nil && store.customServices.isEmpty && state.session.lastError == nil, "The mock session reads nothing")

        // Custom services: trimmed, deduplicated without regard to case, deletable.
        let blank = await store.addCustomService(named: "  \n ")
        check(blank == nil && store.customServices.isEmpty, "A blank name adds nothing")
        let wax = await store.addCustomService(named: "  Wax ")
        check(wax?.name == "Wax" && store.customServices == [wax!], "A name is trimmed and added")
        let again = await store.addCustomService(named: "wAX")
        check(again?.id == wax?.id && store.customServices.count == 1, "A name that exists is returned, not added again")
        let gel = await store.addCustomService(named: "Gel")
        check(store.customServices.map(\.name) == ["Wax", "Gel"], "A new name goes to the end")
        let removed = await store.deleteCustomService(gel!)
        let removedUnknown = await store.deleteCustomService(BackendCustomService(id: UUID(), name: "Unknown"))
        check(removed && removedUnknown && store.customServices == [wax!], "Delete removes the entry; an unknown one changes nothing")

        // The mock ignores the busy lock and the shared error.
        let holding = Task { await state.session.write { try await Task.sleep(nanoseconds: 300_000_000) } }
        for _ in 0..<100 where !state.session.isBusy { try? await Task.sleep(nanoseconds: 5_000_000) }
        check(state.session.isBusy, "A save holds the busy lock")
        // The save cleared the error when it started, so show one now.
        state.session.report(CancellationError())
        let shownError = state.session.lastError
        check(shownError != nil, "An error is showing")
        let busyAdd = await store.addCustomService(named: "Busy")
        let busyDelete = await store.deleteCustomService(busyAdd!)
        check(busyDelete && store.customServices == [wax!] && state.session.isBusy && state.session.lastError == shownError, "The mock leaves the busy lock and the error alone")
        _ = await holding.value

        // A settings copy starts from the source's list and hands its own back.
        let editor = AppDependencies()
        editor.bookingSettingsStore.adoptCustomServices(from: state.bookingSettingsStore)
        let copied = await editor.bookingSettingsStore.addCustomService(named: "wax")
        check(copied?.id == wax?.id && editor.bookingSettingsStore.customServices.count == 1, "A copy does not add a service the source already has")
        let deleted = await editor.bookingSettingsStore.deleteCustomService(wax!)
        state.bookingSettingsStore.adoptCustomServices(from: editor.bookingSettingsStore)
        check(deleted && store.customServices.isEmpty, "A deletion in the copy reaches the source")
        let renewed = await store.addCustomService(named: "Wax")
        check(renewed?.id != wax?.id && store.customServices == [renewed!], "A deleted service is not remembered anywhere")

        // Sign-out empties both lists, so the same name gets a new entry.
        store.apply(BackendBookingPage(slug: "m-test", enabled: true, autoConfirm: true, clientsOnly: false))
        check(store.bookingPage?.slug == "m-test" && store.bookingURL == nil, "A page is applied; the mock session builds no link")
        let before = await store.addCustomService(named: "Brows")
        state.session.logOut()
        check(store.bookingPage == nil && store.customServices.isEmpty, "Sign-out empties the page and the custom services")
        let after = await store.addCustomService(named: "Brows")
        check(after?.id != before?.id && store.customServices == [after!], "A name added after sign-out is a new entry")

        store.apply(BackendBookingPage(slug: "m-test", enabled: true, autoConfirm: nil, clientsOnly: nil))
        store.apply(nil)
        check(store.bookingPage == nil, "Applying no page clears it")
        store.reset()
        check(store.customServices.isEmpty, "Reset empties the custom services")

        // The ViewModel reads the store; the mock session cannot edit.
        let viewModel = BookingSettingsViewModel(store: store)
        check(!viewModel.enabled && !viewModel.autoConfirm && !viewModel.clientsOnly && !viewModel.canEdit, "No page means every switch is off and not editable")
        store.apply(BackendBookingPage(slug: "m-test", enabled: true, autoConfirm: true, clientsOnly: nil))
        check(viewModel.enabled && viewModel.autoConfirm && !viewModel.clientsOnly, "The switches follow the page")
        var changes = 0
        let subscription = viewModel.objectWillChange.sink { _ in changes += 1 }
        store.apply(nil)
        check(changes == 1 && !viewModel.enabled, "A store change redraws the ViewModel's views")
        subscription.cancel()
        let saved = await viewModel.setEnabled(true)
        check(!saved, "The mock session cannot save a switch")

        // Booking links: production builds use the booking origin (MasterAppBookingURL), the
        // others derive the link from the API address.
        let client = BackendClient(baseURL: URL(string: "https://masterapp-staging.onrender.com/v1")!, store: LinkSession())
        let auth = AuthSession(backend: client)
        let derived = BackendBookingSettingsRepository(backend: client, requests: auth, bookingOrigin: nil)
        check(derived.publicURL(slug: "m-test")?.absoluteString == "https://masterapp-staging.onrender.com/book/m-test", "Without a booking origin the link follows the API host")
        let production = BackendBookingSettingsRepository(backend: client, requests: auth, bookingOrigin: URL(string: "https://jazu.me")!)
        check(production.publicURL(slug: "m-test")?.absoluteString == "https://jazu.me/book/m-test", "A booking origin gives jazu.me/book/<slug>")
        withExtendedLifetime(auth) {}
    }

    @MainActor
    private final class LinkSession: SessionStore {
        func read() throws -> StoredSession? { nil }
        func write(_ session: StoredSession) throws {}
        func clear() throws {}
    }
}
