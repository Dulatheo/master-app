import SwiftUI

/// Authorization is one module: phone entry always leads to verification
/// code, so they share one screen with a button-driven animated
/// transition between the two steps (mirroring `RegistrationView`'s
/// pager) instead of being two independently routable `Screen` cases.
/// Registration is presented from here as a `.fullScreenCover` -- since
/// `AuthView` itself is never torn down by that presentation, the cover's
/// native slide-up-from-bottom animation plays out in full both ways.
struct AuthView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack {
            switch appState.authStep {
            case .phoneEntry:
                PhoneEntryStepView()
            case .verificationCode:
                VerificationCodeStepView()
            }
        }
        .id(appState.authStep)
        .transition(
            .asymmetric(
                insertion: .move(edge: appState.isAuthStepMovingForward ? .trailing : .leading).combined(with: .opacity),
                removal: .move(edge: appState.isAuthStepMovingForward ? .leading : .trailing).combined(with: .opacity)
            )
        )
        .fullScreenCover(isPresented: $appState.isRegistrationPresented, onDismiss: appState.handleRegistrationDismissed) {
            RegistrationView()
        }
    }
}

#Preview {
    AuthView().environmentObject(AppState())
}
