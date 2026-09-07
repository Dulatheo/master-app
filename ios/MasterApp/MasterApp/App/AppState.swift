import SwiftUI

/// Top-level destinations that own a place in `RootView`'s switch.
/// Authorization is one `.auth` module (see `AuthStep`); Registration is a
/// `.fullScreenCover` presented on top of `.auth` rather than its own case
/// (see `isRegistrationPresented`), and Client Detail / New Appointment are
/// pushed/presented from inside `MainTabShell` rather than routed here --
/// all three moved off this enum so that native SwiftUI presentation
/// (cover/sheet/stack push) drives their transitions instead of an instant
/// top-level swap.
enum Screen: Equatable {
    case auth
    case home
    case schedule
    case clients
    case notifications
    case more
}

/// The 2 steps of the Authorization module (phone number, then SMS code).
/// Verification code always follows phone entry -- they're one continuous
/// process, not two independently reachable screens.
enum AuthStep: Equatable {
    case phoneEntry
    case verificationCode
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

    @Published var authStep: AuthStep = .phoneEntry

    /// Direction of the last `authStep` change, read by `AuthView` to pick
    /// which edge each step slides in/out from.
    private(set) var isAuthStepMovingForward = true

    func advanceAuthStep() {
        isAuthStepMovingForward = true
        withAnimation(.easeInOut(duration: 0.3)) {
            authStep = .verificationCode
        }
    }

    func goBackAuthStep() {
        isAuthStepMovingForward = false
        withAnimation(.easeInOut(duration: 0.3)) {
            authStep = .phoneEntry
        }
    }

    // MARK: - Registration

    /// Presented as a `.fullScreenCover` from the still-mounted `AuthView`
    /// (native modal presentation gives the "slide up from the bottom"
    /// transition for free) rather than a `Screen` case, so switching it
    /// off doesn't tear down and instantly replace `AuthView` mid-animation.
    @Published var isRegistrationPresented = false

    /// Set right before dismissing the cover, read once dismissal finishes
    /// in `handleRegistrationDismissed()` -- lets us tell "finished the
    /// last step" apart from "backed out of the first step" without
    /// changing `screen` while the cover is still animating away.
    private var registrationCompletedSuccessfully = false

    /// Which Registration step is currently showing. Lives here rather
    /// than as local @State in RegistrationView so it survives that view
    /// being torn down and rebuilt -- e.g. while "Add service" is
    /// presented as a sheet on top of it.
    @Published var registrationStep: RegistrationStep = .aboutYou

    /// Everything typed/picked across all 5 Registration steps. See
    /// `RegistrationDraft` -- one shared struct instead of scattered
    /// per-step @State, so no step's data is lost as the pager moves on.
    @Published var registrationDraft = RegistrationDraft()

    func beginRegistration() {
        isRegistrationPresented = true
    }

    /// Called by `RegistrationView` when its Back button is pressed on the
    /// first step (`completed: false`) or its primary button on the last
    /// step (`completed: true`).
    func exitRegistration(completed: Bool) {
        registrationCompletedSuccessfully = completed
        isRegistrationPresented = false
    }

    /// The cover's `onDismiss` -- runs after the slide-down animation
    /// finishes, so moving on to `.home` never races with that animation.
    func handleRegistrationDismissed() {
        if registrationCompletedSuccessfully {
            screen = .home
        }
        registrationCompletedSuccessfully = false
        registrationStep = .aboutYou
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
        authStep = .phoneEntry
        isAuthStepMovingForward = true
        isRegistrationPresented = false
        registrationCompletedSuccessfully = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        isNewAppointmentPresented = false
    }
}
