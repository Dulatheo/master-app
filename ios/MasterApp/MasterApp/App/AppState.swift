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

/// Bottom sheets, tracked separately from `Screen` since they layer on
/// top of whatever screen is currently showing (specialization/service
/// pickers during Registration).
enum SheetKind: Equatable {
    case specializationPicker
    case customSpecialization
    case servicePicker
    case customService
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .phoneEntry
    @Published var sheet: SheetKind?

    /// Where "New appointment" should return to when cancelled — it can be
    /// opened from Home, Clients, or a Client's detail screen.
    private(set) var previousScreen: Screen = .home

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

    func present(_ sheet: SheetKind) {
        self.sheet = sheet
    }

    func dismissSheet() {
        sheet = nil
    }
}
