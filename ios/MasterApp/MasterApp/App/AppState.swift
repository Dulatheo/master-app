import Combine
import SwiftUI

/// Top-level destinations that own a place in `RootView`'s switch.
/// Authorization is one `.auth` module (phone entry, with verification
/// code pushed on that module's `NavigationStack`). Registration is its
/// own root screen -- not a cover on top of Auth -- so leaving it
/// replaces the current root (Home on success, Auth on back) instead of
/// sliding a modal down onto phone/code. Client Detail / New Appointment
/// are pushed/presented from inside `MainTabShell` rather than routed
/// here, so native stack/sheet presentation drives those transitions.
enum Screen: Equatable {
    case auth
    case registration
    case home
    case schedule
    case clients
    case notifications
    case more
}

/// The 4 paginated steps inside the single Registration screen. Order
/// matters -- it drives both the swipe order and the progress dots.
enum RegistrationStep: Int, CaseIterable {
    case aboutYou
    case myServices
    case workplace
    case workingHours
}

@MainActor
final class AppState: ObservableObject {
    let backend: BackendClient?
    var usesBackend: Bool { backend != nil }
    @Published private(set) var isBusy = false
    @Published private(set) var isRestoringSession: Bool
    @Published private(set) var startupError: String?
    @Published private(set) var lastError: String?
    @Published private(set) var syncWarning: String?
    @Published private(set) var authPhone = ""
    /// The master's sign-in number, shown read-only in the profile.
    @Published private(set) var masterPhone = ""
    @Published private(set) var resendAvailableAt = Date.distantPast
    private var challenge: CodeChallenge?
    private var didBootstrap = false

    init(backend: BackendClient? = nil) {
        self.backend = backend
        isRestoringSession = backend != nil
    }

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var clientsStore: ClientsStore = {
        let store = backend.map { ClientsStore(repository: BackendClientsRepository(backend: $0, requests: self), requests: self, isRemote: true) }
            ?? ClientsStore(repository: MockClientsRepository(), requests: self, isRemote: false, seed: ClientMocks.all)
        clientsChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var clientsChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var promotionsStore: PromotionsStore = {
        let store = backend.map { PromotionsStore(repository: BackendPromotionsRepository(backend: $0, requests: self), requests: self, isRemote: true) }
            ?? PromotionsStore(repository: MockPromotionsRepository(), requests: self, isRemote: false)
        promotionsChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var promotionsChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var breaksStore: BreaksStore = {
        let store = BreaksStore()
        breaksChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var breaksChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    /// A cancelled booking leaves the requests (module 8).
    private(set) lazy var bookingsStore: BookingsStore = {
        let repository: BookingsRepository
        if let backend { repository = BackendBookingsRepository(backend: backend, requests: self) } else { repository = MockBookingsRepository() }
        let store = BookingsStore(
            repository: repository, requests: self, isRemote: backend != nil,
            previewIDs: Set(HomeMocks.todayAppointments.map(\.id)), breaks: breaksStore,
            onCancelled: { [weak self] id in
                guard let self else { return }
                self.bookingRequestsStore.removeAfterDecision(id, hasPending: !self.bookingsStore.pendingBookings.isEmpty)
            })
        bookingsChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var bookingsChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    /// The working hours come from the profile draft and the Home check from `screen`, which stay here until module 8.
    private(set) lazy var scheduleStore: ScheduleStore = {
        let repository: ScheduleRepository
        if let backend { repository = BackendScheduleRepository(backend: backend, requests: self) } else { repository = MockScheduleRepository() }
        let store = ScheduleStore(
            repository: repository, requests: self, isRemote: backend != nil, bookings: bookingsStore, breaks: breaksStore,
            previewAppointments: backend == nil ? HomeMocks.todayAppointments : [],
            previewBreaks: backend == nil ? ScheduleMocks.todayEntries.filter(\.isBreak) : [],
            profile: { [weak self] in self?.registrationDraft ?? RegistrationDraft() },
            isOnHome: { [weak self] in self?.screen == .home })
        scheduleChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var scheduleChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var newAppointmentStore: NewAppointmentStore = {
        let store = NewAppointmentStore(
            requests: self, isRemote: backend != nil, bookings: bookingsStore, clients: clientsStore, breaks: breaksStore,
            schedule: scheduleStore, profile: { [weak self] in self?.registrationDraft ?? RegistrationDraft() })
        newAppointmentChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var newAppointmentChanges: AnyCancellable?

    /// TODO(arch): owned here until AppDependencies assembles the screens' ViewModels (module 8).
    /// It lives as long as the app does, so the quick-create draft survives a rebuild of the views.
    private(set) lazy var scheduleViewModel = ScheduleViewModel(
        schedule: scheduleStore, newAppointment: newAppointmentStore, bookings: bookingsStore, breaks: breaksStore)

    /// TODO(arch): owned here until AppDependencies assembles the screens' ViewModels (module 8).
    private(set) lazy var newAppointmentViewModel = NewAppointmentViewModel(
        store: newAppointmentStore, schedule: scheduleStore, promotions: promotionsStore)

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var bookingSettingsStore: BookingSettingsStore = {
        let store = backend.map { BookingSettingsStore(repository: BackendBookingSettingsRepository(backend: $0, requests: self), requests: self, isRemote: true, bookings: bookingsStore) }
            ?? BookingSettingsStore(repository: MockBookingSettingsRepository(), requests: self, isRemote: false, bookings: bookingsStore)
        bookingSettingsChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var bookingSettingsChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var historyStore: HistoryStore = {
        let store = backend != nil
            ? HistoryStore(repository: BackendHistoryRepository(requests: self), requests: self, isRemote: true, bookings: bookingsStore)
            : HistoryStore(repository: MockHistoryRepository(), requests: self, isRemote: false, bookings: bookingsStore)
        historyChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var historyChanges: AnyCancellable?

    /// TODO(arch): created here until AppDependencies assembles stores (module 8).
    /// Its changes also redraw screens that still observe AppState, as before the split.
    private(set) lazy var bookingRequestsStore: BookingRequestsStore = {
        let store = backend.map { BookingRequestsStore(repository: BackendNotificationsRepository(backend: $0, requests: self), requests: self, isRemote: true, bookings: bookingsStore) }
            ?? BookingRequestsStore(repository: MockNotificationsRepository(), requests: self, isRemote: false, bookings: bookingsStore)
        bookingRequestsChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        return store
    }()
    private var bookingRequestsChanges: AnyCancellable?

    @Published var screen: Screen = .auth
    /// Set before opening More so the appointment-settings sheet appears.
    @Published var openBookingSettings = false

    // MARK: - Onboarding

    private static let introSeenKey = "onboarding.introSeen"

    /// The intro slides run once per install, before the first phone entry.
    @Published private(set) var hasSeenIntro = UserDefaults.standard.bool(forKey: AppState.introSeenKey)

    func finishIntro() {
        hasSeenIntro = true
        UserDefaults.standard.set(true, forKey: Self.introSeenKey)
    }

    /// "All set" screen between the last Registration step and the tab shell.
    @Published private(set) var isRegistrationDonePresented = false

    func leaveRegistrationDone(to screen: Screen) {
        isRegistrationDonePresented = false
        self.screen = screen
    }

    // MARK: - Authorization

    /// Drives Auth's `navigationDestination(isPresented:)` so Get Code
    /// pushes verification as a native stack screen off phone entry.
    @Published var isVerificationCodePresented = false

    func advanceAuthStep() {
        isVerificationCodePresented = true
    }

    func goBackAuthStep() {
        isVerificationCodePresented = false
    }

    // MARK: - Registration

    /// Which Registration step is currently showing. Lives here rather
    /// than as local @State in RegistrationView so it survives that view
    /// being torn down and rebuilt -- e.g. while "Add service" is
    /// presented as a sheet on top of it.
    @Published var registrationStep: RegistrationStep = .aboutYou

    /// Everything typed/picked across all 5 Registration steps. See
    /// `RegistrationDraft` -- one shared struct instead of scattered
    /// per-step @State, so no step's data is lost as the pager moves on.
    @Published var registrationDraft = RegistrationDraft()

    /// Replaces Auth at the RootView level. Registration is not presented
    /// over phone/code, and there is no way back to Auth from here.
    func beginRegistration() {
        screen = .registration
    }

    /// Called by `RegistrationView` when its primary button is pressed on
    /// the last step. There is no path back to Auth from here -- Back on
    /// later steps only pages within Registration.
    func completeRegistration() {
        screen = .home
        isRegistrationDonePresented = true
        registrationStep = .aboutYou
        isVerificationCodePresented = false
    }

    // MARK: - Main app

    private var sessionEpoch = 0
    private var readGenerations: [String: Int] = [:]
    private var homeExtrasTask: Task<Void, Never>?
    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true

    func go(to screen: Screen) {
        self.screen = screen
    }

    /// Clears private UI state. Live callers use signOut() to revoke the
    /// server session and remove the Keychain credential before clearing it.
    func logOut() {
        bookingSettingsStore.reset()
        masterPhone = ""
        screen = .auth
        isVerificationCodePresented = false
        isRegistrationDonePresented = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        openBookingSettings = false
        bookingsStore.reset()
        bookingRequestsStore.reset()
        breaksStore.reset()
        promotionsStore.reset()
        scheduleStore.reset(clearingMarksOf: backend?.credential?.masterID)
        sessionEpoch += 1
        homeExtrasTask?.cancel()
        homeExtrasTask = nil
        historyStore.reset()
        clientsStore.reset()
        notifyBookingRequests = true
        notifyCancellations = true
        newAppointmentStore.reset()
    }

    // MARK: - Server-backed app (previews keep the explicit in-memory mode)

    func restoreSession() async {
        guard let backend, !isBusy, !didBootstrap else { return }
        isBusy = true
        startupError = nil
        defer { isBusy = false }
        do {
            try backend.restoreSession()
            if backend.credential != nil {
                // Installs that were already signed in before the intro existed.
                if !hasSeenIntro { finishIntro() }
                if let id = backend.credential?.masterID { scheduleStore.showCachedMarks(id) }
                let home: HomePage = try await backend.get("home")
                applyHome(home)
                screen = home.master.profileComplete ? .home : .registration
                startHomeExtras()
            }
            didBootstrap = true
            isRestoringSession = false
        } catch let error as BackendError where error.isUnauthorized {
            do {
                try backend.clearSession()
                logOut()
                didBootstrap = true
                isRestoringSession = false
            } catch { startupError = error.localizedDescription }
        } catch { startupError = error.localizedDescription }
    }

    /// Reads never take `isBusy`: that flag disables the whole UI, and SwiftUI
    /// cancels a `.refreshable` task whose view is disabled mid-pull.
    @discardableResult
    func refreshWorkspace() async -> Bool {
        if isRestoringSession { await restoreSession(); return !isRestoringSession }
        guard let backend, backend.credential != nil else { return true }
        if let refreshTask { return await refreshTask.value }
        // Unstructured so a cancelled pull gesture does not abort the request.
        let task = Task { await self.loadWorkspace(backend) }
        refreshTask = task
        defer { refreshTask = nil }
        return await task.value
    }

    private var refreshTask: Task<Bool, Never>?
    private var writeCount = 0

    private func loadWorkspace(_ backend: BackendClient) async -> Bool {
        do {
            if let id = backend.credential?.masterID { scheduleStore.showCachedMarks(id) }
            // Each read waits out a running save and retries if one lands meanwhile.
            let home: HomePage = try await readPage("home")
            applyHome(home)
            try await refreshOpenData(backend, duringWrite: false)
            syncWarning = nil
            return true
        } catch let error as BackendError where error.isUnauthorized {
            do { try backend.clearSession() } catch { lastError = error.localizedDescription; return false }
            logOut()
            lastError = L("backend.sessionExpired")
            return false
        } catch is CancellationError {
            return false
        } catch {
            lastError = error.localizedDescription
            if backend.credential != nil { syncWarning = error.localizedDescription }
            return false
        }
    }

    @discardableResult
    func requestCode(phone: String) async -> Bool {
        guard let backend else { authPhone = phone; advanceAuthStep(); return true }
        return await perform {
            let challenge: CodeChallenge = try await backend.send("auth/request-code", method: "POST", body: ["phone": phone], authenticated: false)
            self.challenge = challenge
            self.authPhone = phone
            self.resendAvailableAt = Date().addingTimeInterval(Double(challenge.retryAfterSeconds))
            self.advanceAuthStep()
        }
    }

    @discardableResult
    func verifyCode(_ code: String) async -> Bool {
        guard let backend else { beginRegistration(); return true }
        return await perform {
            guard let challenge = self.challenge else { throw BackendError.server(401, L("backend.requestCodeAgain")) }
            let verified: VerifiedSession = try await backend.send("auth/verify", method: "POST",
                body: ["challengeId": challenge.challengeId.uuidString.lowercased(), "code": code], authenticated: false)
            try backend.accept(verified)
            self.challenge = nil
            self.isVerificationCodePresented = false
            if let profile = verified.master.profile { self.registrationDraft = profile.applying(to: RegistrationDraft()) }
            self.screen = verified.master.profileComplete ? .home : .registration
            // Authentication already succeeded. A failed first download gets its
            // own retry screen, never another attempt to consume the same code.
            do {
                let home: HomePage = try await backend.get("home")
                self.applyHome(home)
                self.startHomeExtras()
            } catch {
                self.didBootstrap = false
                self.isRestoringSession = true
                self.startupError = error.localizedDescription
            }
        }
    }

    struct PendingAddressChange: Identifiable {
        let id = UUID()
        let preview: AddressPreview
    }
    @Published var pendingAddressChange: PendingAddressChange?
    private var addressDecision: CheckedContinuation<Bool, Never>?
    private(set) var profileSaveCancelled = false
    func resolveAddressChange(_ confirmed: Bool) {
        pendingAddressChange = nil
        addressDecision?.resume(returning: confirmed)
        addressDecision = nil
    }
    @discardableResult
    func saveProfile(_ draft: RegistrationDraft) async -> Bool {
        guard let backend else { registrationDraft = draft; return true }
        guard !isBusy, addressDecision == nil else { return false }
        profileSaveCancelled = false
        do {
            isBusy = true
            let body = try BackendProfile(draft)
            let preview: AddressPreview = try await backend.send("profile/preview", method: "POST", body: body)
            isBusy = false
            if !preview.affected.isEmpty {
                let confirmed = await withCheckedContinuation { continuation in
                    addressDecision = continuation
                    // RootView disables presented UI while busy. Allow that
                    // environment to re-enable before creating the alert, or
                    // UIKit keeps its actions disabled. Reserve the decision
                    // first so another save cannot start during this pause.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        pendingAddressChange = PendingAddressChange(preview: preview)
                    }
                }
                if !confirmed { profileSaveCancelled = true; return false }
            }
            return await perform {
                let result: SavedProfile = try await backend.send("profile?confirmationToken=\(preview.token)", method: "PUT", body: body)
                self.registrationDraft = result.profile.applying(to: draft)
                await self.reloadAfterSave()
            }
        } catch {
            isBusy = false
            lastError = error.localizedDescription
            return false
        }
    }

    /// Settings edit an isolated copy of the state; custom services are saved
    /// immediately, so the copy hands its list back when it closes.
    func adoptCustomServices(from other: AppState) {
        bookingSettingsStore.adoptCustomServices(from: other.bookingSettingsStore)
        masterPhone = other.masterPhone // Read-only phone row in the profile editor.
    }

    @discardableResult
    func signOut() async -> Bool {
        guard let backend else { logOut(); return true }
        return await perform {
            if backend.credential != nil {
                do { try await backend.delete("auth/session") }
                catch let error as BackendError where error.isUnauthorized { /* Already revoked. */ }
            }
            try backend.clearSession()
            self.logOut()
            self.authPhone = ""
            self.challenge = nil
            self.syncWarning = nil
            self.resendAvailableAt = .distantPast
            self.isRestoringSession = false
            self.startupError = nil
        }
    }

    private func perform(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        writeCount += 1
        defer { writeCount += 1 }
        lastError = nil
        do {
            try await work()
            isBusy = false
            return true
        } catch let error as BackendError where error.isUnauthorized && backend?.credential != nil {
            do { try backend?.clearSession(); logOut(); lastError = L("backend.sessionExpired") }
            catch { lastError = error.localizedDescription }
        } catch { lastError = error.localizedDescription }
        isBusy = false
        // RootView disables the whole UI (sheets included) while busy. Callers show
        // an error alert right after this returns; an alert built in the same update
        // as `isBusy = false` keeps its buttons disabled forever. Let the screen
        // re-enable first.
        try? await Task.sleep(nanoseconds: 50_000_000)
        return false
    }

    private func reloadAfterSave() async {
        guard let backend else { return }
        do {
            let home: HomePage = try await backend.get("home")
            applyHome(home)
            scheduleStore.beginSaveRefresh()
            try await refreshOpenData(backend, duringWrite: true)
            scheduleStore.finishSaveRefresh()
            syncWarning = nil
        } catch { syncWarning = L("backend.savedRefreshFailed") }
    }

    /// Secondary startup resources never hold the first screen behind the splash.
    private func startHomeExtras() {
        homeExtrasTask?.cancel()
        homeExtrasTask = Task {
            async let marks: Void = loadMarkedDays()
            async let requests: Void = bookingRequestsStore.load()
            _ = await (marks, requests)
        }
    }

    /// Calendar dots only: on failure the cached dots stay and two quiet retries
    /// follow; the "saved but not refreshed" bar is not for this.
    private func loadMarkedDays() async {
        for attempt in 0..<3 {
            do {
                if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
                let page: MarkedDaysPage = try await readPage("marked-days")
                if let id = backend?.credential?.masterID { scheduleStore.applyMarked(page.days, master: id) }
                return
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
    }

    /// Refresh only the selected/changed dates, never every date visited this session.
    /// Inside a save (`duringWrite`) every read belongs to that save. A pull to
    /// refresh reads like any screen: it waits for a save and retries after one.
    private func refreshOpenData(_ backend: BackendClient, duringWrite: Bool) async throws {
        let writesBefore = writeCount
        func check() throws { if duringWrite && writeCount != writesBefore { throw CancellationError() } }
        let marks: MarkedDaysPage = try await readPage("marked-days", duringWrite: duringWrite)
        try check()
        let page: BookingPageView = try await readPage("booking-page", duringWrite: duringWrite)
        try check()
        let generation = bookingRequestsStore.beginRefresh()
        let requests: BookingRequestPage = try await readPage(BackendNotificationsRepository.requestsPath, duringWrite: duringWrite)
        try check()
        if let id = backend.credential?.masterID { scheduleStore.applyMarked(marks.days, master: id) }
        bookingSettingsStore.apply(page.bookingPage)
        bookingsStore.setMonthDone(page.monthDone)
        bookingRequestsStore.apply(requests.items, ifCurrent: generation)
        for day in scheduleStore.daysToRead() {
            let one: DayPage = try await readPage("days/\(day)", duringWrite: duringWrite)
            try check()
            scheduleStore.applyDay(one)
        }
        if clientsStore.isLoaded {
            let list: ClientListPage = try await readPage("clients", duringWrite: duringWrite)
            try check()
            clientsStore.apply(ClientRoster(list))
        }
        if historyStore.isLoaded {
            // TODO(arch): the refresh read stays here until Session leaves AppState (module 8): its errors are handled by the callers.
            let path = historyStore.beginRefresh()
            let past: HistoryPage = try await readPage(path, duringWrite: duringWrite)
            try check()
            historyStore.apply(past)
        }
    }

    /// A late read must not roll back a write, a newer read, or a different session.
    private func readPage<T: Decodable>(_ path: String, duringWrite: Bool = false) async throws -> T {
        guard let backend, let master = backend.credential?.masterID else { throw CancellationError() }
        let epoch = sessionEpoch
        while isBusy && !duringWrite && epoch == sessionEpoch { try await Task.sleep(nanoseconds: 25_000_000) }
        guard epoch == sessionEpoch, backend.credential?.masterID == master else { throw CancellationError() }
        let generation = (readGenerations[path] ?? 0) + 1
        readGenerations[path] = generation
        func current() -> Bool {
            sessionEpoch == epoch && backend.credential?.masterID == master && readGenerations[path] == generation
        }
        while current() {
            try Task.checkCancellation()
            while isBusy && !duringWrite && current() { try await Task.sleep(nanoseconds: 25_000_000) }
            guard current() else { break }
            let revision = writeCount
            do {
                let value: T = try await backend.get(path)
                try Task.checkCancellation()
                guard current() else { break }
                if revision == writeCount && (duringWrite || !isBusy) { return value }
            } catch is CancellationError { throw CancellationError() }
            catch {
                guard current() else { break }
                if revision == writeCount && (duringWrite || !isBusy) { throw error }
            }
            if duringWrite { break }
        }
        throw CancellationError()
    }

    private func applyHome(_ page: HomePage) {
        masterPhone = page.master.phone
        if let profile = page.master.profile { registrationDraft = profile.applying(to: registrationDraft) }
        scheduleStore.applyHome(day: page.day, events: page.events, closed: page.closed)
    }

}

// TODO(arch): the request rules move to Core with Session (module 8).
extension AppState: RequestCoordinator {
    func read<T: Decodable>(_ path: String) async throws -> T { try await readPage(path) }
    func write(_ work: () async throws -> Void) async -> Bool { await perform(work) }
    func refreshAfterSave() async { await reloadAfterSave() }
    func report(_ error: Error) { lastError = error.localizedDescription }
}
