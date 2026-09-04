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
            case .aboutYou:
                AboutYouView()
            case .myWork:
                MyWorkView()
            case .workplace:
                WorkplaceView()
            case .myServices:
                MyServicesView()
            case .addService:
                AddServiceView()
            case .workingHours:
                WorkingHoursView()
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
