import SwiftUI

/// Routes to the current `Screen`. Deliberately exhaustive (no `default`
/// branch): every `Screen` case now has a real view, so if a future case
/// is added without wiring it up here, this fails to compile instead of
/// silently showing nothing.
struct RootView: View {
    @StateObject private var appState = AppState()

    var body: some View {
        Group {
            switch appState.screen {
            case .phoneEntry:
                PhoneEntryView()
            case .verificationCode:
                VerificationCodeView()
            case .registration:
                RegistrationView()
            case .home, .schedule, .clients, .notifications, .more:
                MainTabShell()
            case .clientDetail:
                ClientDetailView()
            case .newAppointment:
                NewAppointmentView()
            }
        }
        .environmentObject(appState)
    }
}

#Preview {
    RootView()
}
