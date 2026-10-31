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

/// TODO(arch): what is left here is navigation, onboarding, registration and the profile save;
/// they move out and AppState is deleted (module 8b).
@MainActor
final class AppState: ObservableObject {
    let dependencies: AppDependencies
    var session: AuthSession { dependencies.session }
    /// The master's sign-in number, shown read-only in the profile.
    @Published private(set) var masterPhone = ""
    private var changes: [AnyCancellable] = []

    init(dependencies: AppDependencies) {
        self.dependencies = dependencies
        dependencies.session.host = self
        // Their changes also redraw screens that still observe AppState, as before the split.
        let publishers = [
            dependencies.session.objectWillChange, dependencies.clientsStore.objectWillChange,
            dependencies.promotionsStore.objectWillChange, dependencies.breaksStore.objectWillChange,
            dependencies.bookingsStore.objectWillChange, dependencies.scheduleStore.objectWillChange,
            dependencies.newAppointmentStore.objectWillChange, dependencies.bookingSettingsStore.objectWillChange,
            dependencies.historyStore.objectWillChange, dependencies.bookingRequestsStore.objectWillChange,
        ]
        changes = publishers.map { publisher in publisher.sink { [weak self] _ in self?.objectWillChange.send() } }
    }

    convenience init(backend: BackendClient? = nil) {
        self.init(dependencies: AppDependencies(backend: backend))
    }

    // TODO(arch): legacy views read the stores here until they get them from the environment (module 8b).
    var clientsStore: ClientsStore { dependencies.clientsStore }
    var promotionsStore: PromotionsStore { dependencies.promotionsStore }
    var breaksStore: BreaksStore { dependencies.breaksStore }
    var bookingsStore: BookingsStore { dependencies.bookingsStore }
    var scheduleStore: ScheduleStore { dependencies.scheduleStore }
    var newAppointmentStore: NewAppointmentStore { dependencies.newAppointmentStore }
    var bookingSettingsStore: BookingSettingsStore { dependencies.bookingSettingsStore }
    var historyStore: HistoryStore { dependencies.historyStore }
    var bookingRequestsStore: BookingRequestsStore { dependencies.bookingRequestsStore }
    var scheduleViewModel: ScheduleViewModel { dependencies.scheduleViewModel }
    var newAppointmentViewModel: NewAppointmentViewModel { dependencies.newAppointmentViewModel }

    // TODO(arch): navigation moves to AppRouter (module 8b).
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

    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true

    func go(to screen: Screen) {
        self.screen = screen
    }

    // MARK: - Profile save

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
        guard let backend = session.backend else { registrationDraft = draft; return true }
        guard !session.isBusy, addressDecision == nil else { return false }
        profileSaveCancelled = false
        do {
            session.setBusy(true)
            let body = try BackendProfile(draft)
            let preview: AddressPreview = try await backend.send("profile/preview", method: "POST", body: body)
            session.setBusy(false)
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
            return await session.write {
                let result: SavedProfile = try await backend.send("profile?confirmationToken=\(preview.token)", method: "PUT", body: body)
                self.registrationDraft = result.profile.applying(to: draft)
                await self.session.refreshAfterSave()
            }
        } catch {
            session.setBusy(false)
            session.report(error)
            return false
        }
    }

    /// Settings edit an isolated copy of the state; custom services are saved
    /// immediately, so the copy hands its list back when it closes.
    func adoptCustomServices(from other: AppState) {
        bookingSettingsStore.adoptCustomServices(from: other.bookingSettingsStore)
        masterPhone = other.masterPhone // Read-only phone row in the profile editor.
    }
}

// TODO(arch): AppState implements this until Router and Registration leave it (module 8b).
extension AppState: SessionHost {
    var profile: RegistrationDraft { registrationDraft }
    var isOnHome: Bool { screen == .home }

    func sessionDidRequestCode() { advanceAuthStep() }

    func sessionDidSignInPreview() { beginRegistration() }

    func sessionDidVerify(_ master: BackendMaster) {
        isVerificationCodePresented = false
        if let profile = master.profile { registrationDraft = profile.applying(to: RegistrationDraft()) }
        screen = master.profileComplete ? .home : .registration
    }

    func sessionWillRestore() {
        if !hasSeenIntro { finishIntro() }
    }

    func sessionDidOpen(profileComplete: Bool) {
        screen = profileComplete ? .home : .registration
    }

    func sessionDidLoadHome(_ master: BackendMaster) {
        masterPhone = master.phone
        if let profile = master.profile { registrationDraft = profile.applying(to: registrationDraft) }
    }

    func sessionDidEnd() {
        masterPhone = ""
        screen = .auth
        isVerificationCodePresented = false
        isRegistrationDonePresented = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        openBookingSettings = false
        notifyBookingRequests = true
        notifyCancellations = true
    }
}
