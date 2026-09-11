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
                .navigationTitle(Strings.Auth.appBadge)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .navigationDestination(isPresented: $appState.isVerificationCodePresented) {
                    VerificationCodeStepView()
                        .navigationTitle(Strings.Auth.codeTitle)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbarColorScheme(.light, for: .navigationBar)
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }
}

#Preview {
    AuthView().environmentObject(AppState())
}
