import SwiftUI

/// Routes to the current `Screen`. Deliberately exhaustive (no `default`
/// branch): every `Screen` case now has a real view, so if a future case
/// is added without wiring it up here, this fails to compile instead of
/// silently showing nothing.
///
/// Registration is a root destination here, not a modal over Auth. That
/// way Confirm replaces phone/code with the registration flow, and
/// finishing it replaces registration with the tab shell -- nothing
/// slides back down onto the auth screens.
///
/// Cross-fades only fire when the *root destination* changes (Auth,
/// Registration, Main). Tab switches inside MainTabShell stay instant.
struct RootView: View {
    @StateObject private var appState = AppState()

    var body: some View {
        ZStack {
            switch destination {
            case .auth:
                AuthView()
                    .transition(.opacity)
            case .registration:
                RegistrationView()
                    .transition(.opacity)
            case .main:
                MainTabShell()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: destination)
        .background(AppColor.screenBackground.ignoresSafeArea())
        // Our palette is deliberately light; system chrome must match it.
        .preferredColorScheme(.light)
        .tint(AppColor.brand)
        .environmentObject(appState)
    }

    /// Coarser than `Screen`: the three mutually exclusive roots. Using
    /// this as the animation key avoids fading MainTabShell on every tab tap.
    private var destination: RootDestination {
        switch appState.screen {
        case .auth: return .auth
        case .registration: return .registration
        case .home, .schedule, .clients, .notifications, .more: return .main
        }
    }
}

private enum RootDestination: Equatable {
    case auth
    case registration
    case main
}

#Preview {
    RootView()
}
