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

    // MARK: - Registration mock state
    //
    // Carried in AppState (rather than screen-local @State) because two
    // separate Registration screens read/write the same values in-session:
    // My Work picks the specialization that Add Service filters its
    // service list by, and My Services / Add Service share the running
    // list of services being built up. None of this persists between app
    // launches -- it's in-memory only, matching the rest of the mock data.
    @Published var specialization: String?
    @Published var customSpecializations: [String] = []
    @Published var services: [MockService] = []
    @Published var customServiceNames: [String] = []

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
}
