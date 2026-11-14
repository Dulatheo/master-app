import SwiftUI

/// Authorization is one module: phone entry is the stack root, and
/// verification code is pushed onto that stack (`AppRouter.advanceAuthStep()`).
/// Confirming the code switches `RootView` to Registration -- this view
/// is replaced, not covered.
struct AuthView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var session: AuthSession

    var body: some View {
        NavigationStack {
            PhoneEntryStepView()
                .navigationTitle(Strings.Auth.appBadge)
                .supportHelpButton()
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .navigationDestination(isPresented: $router.isVerificationCodePresented) {
                    VerificationCodeStepView(type: .createAccount, source: session)
                        .navigationBarTitleDisplayMode(.inline)
                        .supportHelpButton()
                        .toolbarColorScheme(.light, for: .navigationBar)
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }
}

#Preview {
    AuthView().appEnvironment(AppDependencies())
}
