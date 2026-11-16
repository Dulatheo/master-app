import SwiftUI

/// What the session needs from the screens' state: the navigation and onboarding steps that follow
/// a sign-in, a restore or a sign-out. `AppSessionHost` implements it.
@MainActor
protocol SessionHost: AnyObject {
    /// The code was requested: the verification step opens.
    func sessionDidRequestCode()
    /// The mock session "verified" a code: registration opens.
    func sessionDidSignInPreview()
    /// A code was accepted: the code step closes, the profile is taken and the screen is chosen.
    func sessionDidVerify(_ master: BackendMaster)
    /// A signed-in install is restored: the intro counts as seen.
    func sessionWillRestore()
    /// A restore loaded Home: the screen is chosen by the profile.
    func sessionDidOpen(profileComplete: Bool)
    /// A Home response: the master's phone and profile are taken.
    func sessionDidLoadHome(_ master: BackendMaster)
    /// The session ended: private UI state and navigation are cleared.
    func sessionDidEnd()
}

/// Every store the session resets and refreshes.
struct SessionStores {
    let clients: ClientsStore
    let promotions: PromotionsStore
    let breaks: BreaksStore
    let bookings: BookingsStore
    let schedule: ScheduleStore
    let newAppointment: NewAppointmentStore
    let bookingSettings: BookingSettingsStore
    let history: HistoryStore
    let bookingRequests: BookingRequestsStore
    let subscription: SubscriptionStore
}

/// Who is signed in: sign-in by code, session restore, workspace refresh, sign-out, and the
/// busy, error and sync state every screen shares. It is also the `RequestCoordinator`.
@MainActor
final class AuthSession: ObservableObject {
    let backend: BackendClient?
    var usesBackend: Bool { backend != nil }
    @Published private(set) var isBusy = false
    @Published private(set) var isRestoringSession: Bool
    @Published private(set) var startupError: String?
    @Published private(set) var lastError: String?
    @Published private(set) var syncWarning: String?
    @Published private(set) var authPhone = ""
    @Published private(set) var resendAvailableAt = Date.distantPast
    private var challenge: CodeChallenge?
    private var didBootstrap = false
    /// Bumped whenever the session ends; a screen that captured it can tell its data is stale.
    private(set) var sessionEpoch = 0
    private var readGenerations: [String: Int] = [:]
    private var homeExtrasTask: Task<Void, Never>?
    private var refreshTask: Task<Bool, Never>?
    private var writeCount = 0

    weak var host: SessionHost?
    private(set) var stores: SessionStores?

    init(backend: BackendClient? = nil) {
        self.backend = backend
        isRestoringSession = backend != nil
    }

    /// The stores need the session to be built, so they are handed over right after.
    func attach(_ stores: SessionStores) {
        self.stores = stores
    }

    private var s: SessionStores {
        guard let stores else { preconditionFailure("AuthSession used before its stores were attached") }
        return stores
    }

    /// Clears private UI state. Live callers use signOut() to revoke the
    /// server session and remove the Keychain credential before clearing it.
    func logOut() {
        s.bookingSettings.reset()
        host?.sessionDidEnd()
        s.bookings.reset()
        s.bookingRequests.reset()
        s.breaks.reset()
        s.promotions.reset()
        s.schedule.reset(clearingMarksOf: backend?.credential?.masterID)
        sessionEpoch += 1
        homeExtrasTask?.cancel()
        homeExtrasTask = nil
        s.history.reset()
        s.clients.reset()
        s.newAppointment.reset()
        s.subscription.reset()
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
                host?.sessionWillRestore()
                if let id = backend.credential?.masterID { s.schedule.showCachedMarks(id) }
                let home: HomePage = try await backend.get("home")
                applyHome(home)
                host?.sessionDidOpen(profileComplete: home.master.profileComplete)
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

    private func loadWorkspace(_ backend: BackendClient) async -> Bool {
        do {
            if let id = backend.credential?.masterID { s.schedule.showCachedMarks(id) }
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
        guard let backend else { authPhone = phone; host?.sessionDidRequestCode(); return true }
        return await perform {
            let challenge: CodeChallenge = try await backend.send("auth/request-code", method: "POST", body: ["phone": phone], authenticated: false)
            self.challenge = challenge
            self.authPhone = phone
            self.resendAvailableAt = Date().addingTimeInterval(Double(challenge.retryAfterSeconds))
            self.host?.sessionDidRequestCode()
        }
    }

    @discardableResult
    func verifyCode(_ code: String) async -> Bool {
        guard let backend else { host?.sessionDidSignInPreview(); return true }
        return await perform {
            guard let challenge = self.challenge else { throw BackendError.server(401, L("backend.requestCodeAgain")) }
            let verified: VerifiedSession = try await backend.send("auth/verify", method: "POST",
                body: ["challengeId": challenge.challengeId.uuidString.lowercased(), "code": code], authenticated: false)
            try backend.accept(verified)
            self.challenge = nil
            self.host?.sessionDidVerify(verified.master)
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

    @discardableResult
    func signOut() async -> Bool {
        guard let backend else { logOut(); return true }
        return await perform {
            if backend.credential != nil {
                do { try await backend.delete("auth/session") }
                catch let error as BackendError where error.isUnauthorized { /* Already revoked. */ }
            }
            try backend.clearSession()
            self.clearLocalState()
        }
    }

    /// After the server deleted the account: the same local sign-out as `signOut`, without the
    /// `DELETE auth/session` call, since the server session is already gone. Runs inside a save.
    func endAfterAccountDeletion() {
        // The data is already gone from the server, so a Keychain failure must not keep the master in.
        do { try backend?.clearSession() } catch { lastError = error.localizedDescription }
        clearLocalState()
    }

    private func clearLocalState() {
        logOut()
        authPhone = ""
        challenge = nil
        syncWarning = nil
        resendAvailableAt = .distantPast
        isRestoringSession = false
        startupError = nil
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
            s.schedule.beginSaveRefresh()
            try await refreshOpenData(backend, duringWrite: true)
            s.schedule.finishSaveRefresh()
            syncWarning = nil
        } catch { syncWarning = L("backend.savedRefreshFailed") }
    }

    /// Secondary startup resources never hold the first screen behind the splash.
    private func startHomeExtras() {
        homeExtrasTask?.cancel()
        homeExtrasTask = Task {
            async let marks: Void = loadMarkedDays()
            async let requests: Void = s.bookingRequests.load()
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
                if let id = backend?.credential?.masterID { s.schedule.applyMarked(page.days, master: id) }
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
        let generation = s.bookingRequests.beginRefresh()
        let requests: BookingRequestPage = try await readPage(BackendNotificationsRepository.requestsPath, duringWrite: duringWrite)
        try check()
        if let id = backend.credential?.masterID { s.schedule.applyMarked(marks.days, master: id) }
        s.bookingSettings.apply(page.bookingPage)
        s.bookings.setMonthDone(page.monthDone)
        s.bookingRequests.apply(requests.items, ifCurrent: generation)
        for day in s.schedule.daysToRead() {
            let one: DayPage = try await readPage("days/\(day)", duringWrite: duringWrite)
            try check()
            s.schedule.applyDay(one)
        }
        if s.clients.isLoaded {
            let list: ClientListPage = try await readPage("clients", duringWrite: duringWrite)
            try check()
            s.clients.apply(ClientRoster(list))
        }
        if s.history.isLoaded {
            let path = s.history.beginRefresh()
            let past: HistoryPage = try await readPage(path, duringWrite: duringWrite)
            try check()
            s.history.apply(past)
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
        host?.sessionDidLoadHome(page.master)
        s.schedule.applyHome(day: page.day, events: page.events, closed: page.closed)
    }
}

extension AuthSession: RequestCoordinator {
    func hold<T>(_ work: () async throws -> T) async throws -> T {
        isBusy = true
        defer { isBusy = false }
        return try await work()
    }
    func read<T: Decodable>(_ path: String) async throws -> T { try await readPage(path) }
    func write(_ work: () async throws -> Void) async -> Bool { await perform(work) }
    func refreshAfterSave() async { await reloadAfterSave() }
    func report(_ error: Error) { lastError = error.localizedDescription }
}
