import Foundation

/// The 4 paginated steps inside the single Registration screen. Order
/// matters -- it drives both the swipe order and the progress dots.
enum RegistrationStep: Int, CaseIterable {
    case aboutYou
    case myServices
    case workplace
    case workingHours
}

/// Onboarding and registration progress: the one-time intro, the Registration step that is showing,
/// and the "All set" screen. The data typed into the steps lives in `ProfileStore`.
@MainActor
final class RegistrationFlow: ObservableObject {
    private static let introSeenKey = "onboarding.introSeen"

    private let router: AppRouter

    /// The intro slides run once per install, before the first phone entry.
    @Published private(set) var hasSeenIntro = UserDefaults.standard.bool(forKey: RegistrationFlow.introSeenKey)
    /// "All set" screen between the last Registration step and the tab shell.
    @Published private(set) var isRegistrationDonePresented = false
    /// Which Registration step is currently showing. Lives here rather
    /// than as local @State in RegistrationView so it survives that view
    /// being torn down and rebuilt -- e.g. while "Add service" is
    /// presented as a sheet on top of it.
    @Published var registrationStep: RegistrationStep = .aboutYou

    init(router: AppRouter) {
        self.router = router
    }

    func finishIntro() {
        hasSeenIntro = true
        UserDefaults.standard.set(true, forKey: Self.introSeenKey)
    }

    func leaveRegistrationDone(to screen: Screen) {
        isRegistrationDonePresented = false
        router.screen = screen
    }

    /// Replaces Auth at the RootView level. Registration is not presented
    /// over phone/code, and there is no way back to Auth from here.
    func beginRegistration() {
        router.screen = .registration
    }

    /// Called by `RegistrationView` when its primary button is pressed on
    /// the last step. There is no path back to Auth from here -- Back on
    /// later steps only pages within Registration.
    func completeRegistration() {
        router.screen = .home
        isRegistrationDonePresented = true
        registrationStep = .aboutYou
        router.isVerificationCodePresented = false
    }

    /// Sign-out: the intro stays seen.
    func reset() {
        isRegistrationDonePresented = false
        registrationStep = .aboutYou
    }
}
