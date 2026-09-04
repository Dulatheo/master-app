import SwiftUI

/// Every screen in the app. This mirrors the prototype's flat
/// `state.screen` router (a single source of truth for "what's on screen"
/// rather than a nested navigation stack) — appropriate here since the
/// design itself never nests more than one level deep.
enum Screen: Equatable {
    // Authorization
    case phoneEntry
    case verificationCode

    // Registration
    case aboutYou
    case myWork
    case workplace
    case myServices
    case addService
    case workingHours

    // Main app
    case home
    case schedule
    case clients
    case clientDetail
    case newAppointment
    case notifications
    case more
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .phoneEntry

    /// Where "New appointment" should return to when cancelled — it can be
    /// opened from Home, Clients, or a Client's detail screen.
    private(set) var previousScreen: Screen = .home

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
