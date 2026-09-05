import SwiftUI

/// Every screen in the app. This mirrors the prototype's flat
/// `state.screen` router (a single source of truth for "what's on screen"
/// rather than a nested navigation stack) — appropriate here since the
/// design itself never nests more than one level deep.
enum Screen: Equatable {
    // Authorization
    case phoneEntry
    case verificationCode

    // Registration is a single screen with paginated steps inside it
    // (see `RegistrationStep`) -- "Add service" is a sheet presented on
    // top of it, not a separate Screen.
    case registration

    // Main app
    case home
    case schedule
    case clients
    case clientDetail
    case newAppointment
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
    @Published var screen: Screen = .phoneEntry

    /// Where "New appointment" should return to when cancelled — it can be
    /// opened from Home, Clients, or a Client's detail screen.
    private(set) var previousScreen: Screen = .home

    /// Which Registration step is currently showing. Lives here rather
    /// than as local @State in RegistrationView so it survives that view
    /// being torn down and rebuilt -- e.g. while "Add service" is
    /// presented as a sheet on top of it.
    @Published var registrationStep: RegistrationStep = .aboutYou

    /// Everything typed/picked across all 5 Registration steps. See
    /// `RegistrationDraft` -- one shared struct instead of scattered
    /// per-step @State, so no step's data is lost as the pager moves on.
    @Published var registrationDraft = RegistrationDraft()

    /// Which client Client Detail shows -- set right before navigating
    /// there from the Clients list.
    @Published var selectedClientID: Client.ID?

    func go(to screen: Screen) {
        self.screen = screen
    }

    func openNewAppointment(from screen: Screen) {
        previousScreen = screen
        go(to: .newAppointment)
    }

    func cancelNewAppointment() {
        go(to: previousScreen)
    }

    /// Resets everything back to a fresh install and returns to phone
    /// entry -- lets a tester run through the whole app again without
    /// force-quitting. Nothing here was ever persisted, so "logging
    /// out" is just discarding this session's in-memory state.
    func logOut() {
        screen = .phoneEntry
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        selectedClientID = nil
    }
}
