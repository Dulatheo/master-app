import Foundation

/// The online booking page and the master's own service names, shared by the booking settings,
/// the More link card, Notifications, the share buttons and the service picker.
@MainActor
final class BookingSettingsStore: ObservableObject {
    @Published private(set) var bookingPage: BackendBookingPage?
    /// Service names this master added to the catalog; never shared with others.
    @Published private(set) var customServices: [BackendCustomService] = []

    /// False in previews and the mock session: there is nothing to fetch or save.
    let isRemote: Bool
    private let repository: BookingSettingsRepository
    private unowned let requests: RequestCoordinator
    private let onMonthDone: (Int) -> Void

    /// [onMonthDone] receives the month's finished-visit count that comes with the page.
    /// TODO(arch): moves to BookingsStore (module 6).
    init(repository: BookingSettingsRepository, requests: RequestCoordinator, isRemote: Bool, onMonthDone: @escaping (Int) -> Void) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.onMonthDone = onMonthDone
    }

    /// The public booking address; its slug stays the same when the page is switched off.
    var bookingURL: URL? {
        guard let page = bookingPage else { return nil }
        return repository.publicURL(slug: page.slug)
    }

    // MARK: Reads

    func loadPage() async {
        guard isRemote else { return }
        do {
            let page = try await repository.page()
            bookingPage = page.bookingPage
            onMonthDone(page.monthDone)
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    func loadCustomServices() async {
        guard isRemote else { return }
        do {
            customServices = try await repository.customServices()
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    // MARK: Page saves

    func setEnabled(_ enabled: Bool) async -> Bool { await update("enabled", enabled) }

    func setAutoConfirm(_ enabled: Bool) async -> Bool { await update("autoConfirm", enabled) }

    func setClientsOnly(_ enabled: Bool) async -> Bool { await update("clientsOnly", enabled) }

    /// The mock session has no page to save.
    private func update(_ field: String, _ value: Bool) async -> Bool {
        guard isRemote else { return false }
        return await requests.write {
            bookingPage = try await repository.updatePage(field: field, value: value)
        }
    }

    // MARK: Custom services

    /// Returns the saved entry; adding a name that already exists returns that entry.
    func addCustomService(named name: String) async -> BackendCustomService? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard isRemote else {
            if let existing = existingService(named: name) { return existing }
            guard let created = try? await repository.createCustomService(name: name) else { return nil }
            if let existing = existingService(named: name) { return existing }
            customServices.append(created)
            return created
        }
        var created: BackendCustomService?
        _ = await requests.write {
            let result = try await repository.createCustomService(name: name)
            if !customServices.contains(where: { $0.id == result.id }) { customServices.append(result) }
            created = result
        }
        return created
    }

    func deleteCustomService(_ service: BackendCustomService) async -> Bool {
        guard isRemote else { customServices.removeAll { $0.id == service.id }; return true }
        return await requests.write {
            try await repository.deleteCustomService(id: service.id)
            customServices.removeAll { $0.id == service.id }
        }
    }

    private func existingService(named name: String) -> BackendCustomService? {
        customServices.first { $0.name.lowercased() == name.lowercased() }
    }

    // MARK: Updates from AppState
    // TODO(arch): AppState calls these until Session leaves it (module 8).

    /// A refresh read the page itself, so it is applied here.
    func apply(_ page: BackendBookingPage?) {
        bookingPage = page
    }

    /// Settings edit an isolated copy of the state; its list is handed back when it closes.
    func adoptCustomServices(from other: BookingSettingsStore) {
        customServices = other.customServices
    }

    /// Sign-out empties the page and the custom services.
    func reset() {
        bookingPage = nil
        customServices = []
    }
}
