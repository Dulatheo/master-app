import SwiftUI

/// Routes to the current `Screen`. Screens land here stage by stage;
/// until a case is implemented it falls through to the design system
/// preview so the app always builds and shows something meaningful.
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
            default:
                DesignSystemPreviewView()
            }
        }
        .environmentObject(appState)
    }
}

#Preview {
    RootView()
}
