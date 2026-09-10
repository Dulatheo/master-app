import SwiftUI

/// Authorization is one module: phone entry is the stack root, and
/// verification code is pushed onto that stack (`AppState.advanceAuthStep()`).
/// Confirming the code switches `RootView` to Registration -- this view
/// is replaced, not covered.
struct AuthView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        NavigationStack {
            PhoneEntryStepView()
                .toolbar(.hidden, for: .navigationBar)
                .navigationDestination(isPresented: $appState.isVerificationCodePresented) {
                    VerificationCodeStepView()
                        .toolbar(.hidden, for: .navigationBar)
                        .navigationBarBackButtonHidden(true)
                }
        }
    }
}

#Preview {
    AuthView().environmentObject(AppState())
}
