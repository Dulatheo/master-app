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

/// The root screen and the cross-feature navigation requests.
@MainActor
final class AppRouter: ObservableObject {
    @Published var screen: Screen = .auth
    /// Set before opening More so the appointment-settings sheet appears.
    @Published var openBookingSettings = false
    /// Set before opening Clients so its list shows the "long ago" group.
    @Published var openLapsedClients = false
    /// Set before opening More so it shows the Subscription screen.
    @Published var openSubscription = false
    /// Drives Auth's `navigationDestination(isPresented:)` so Get Code
    /// pushes verification as a native stack screen off phone entry.
    @Published var isVerificationCodePresented = false

    func go(to screen: Screen) {
        self.screen = screen
    }

    /// The report's "haven't visited lately": the Clients tab, filtered to that group.
    func showLapsedClients() {
        openLapsedClients = true
        go(to: .clients)
    }

    /// A feature paywall's "View subscription": More → Subscription.
    func showSubscription() {
        openSubscription = true
        go(to: .more)
    }

    func advanceAuthStep() {
        isVerificationCodePresented = true
    }

    /// Back to phone entry, as after a sign-out.
    func reset() {
        screen = .auth
        isVerificationCodePresented = false
        openBookingSettings = false
        openLapsedClients = false
        openSubscription = false
    }
}
