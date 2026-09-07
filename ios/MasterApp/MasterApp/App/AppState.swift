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

/// The 5 paginated steps inside the single Registration screen. Order
/// matters -- it drives both the swipe order and the progress dots.
enum RegistrationStep: Int, CaseIterable {
    case aboutYou
    case myWork
    case workplace
    case myServices
    case workingHours
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .auth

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
    /// over phone/code, so finishing or backing out never slides a cover
    /// down onto those screens.
    func beginRegistration() {
        screen = .registration
    }

    /// Called by `RegistrationView` when its Back button is pressed on the
    /// first step (`completed: false`) or its primary button on the last
    /// step (`completed: true`).
    func exitRegistration(completed: Bool) {
        screen = completed ? .home : .auth
        registrationStep = .aboutYou
        if completed {
            isVerificationCodePresented = false
        }
    }

    // MARK: - Main app

    /// Presented as a `.sheet` from `MainTabShell`, the common ancestor of
    /// every place "+ New appointment" can be tapped from (Home, Schedule,
    /// the Clients list, and a Client's own detail screen).
    @Published var isNewAppointmentPresented = false

    func openNewAppointment() {
        isNewAppointmentPresented = true
    }

    func go(to screen: Screen) {
        self.screen = screen
    }

    /// Resets everything back to a fresh install and returns to phone
    /// entry -- lets a tester run through the whole app again without
    /// force-quitting. Nothing here was ever persisted, so "logging
    /// out" is just discarding this session's in-memory state.
    func logOut() {
        screen = .auth
        isVerificationCodePresented = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        isNewAppointmentPresented = false
    }
}
