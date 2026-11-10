import Foundation

/// The code-entry type and `AuthSession` as its source, in mock mode (no backend).
@main
struct CodeVerificationTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    private static func drive<S: CodeVerificationSource>(_ source: S, session: AuthSession, router: AppRouter) async {
        check(source.phone == session.authPhone && source.phone == "+77000000001", "The source phone is the session phone")
        check(source.isBusy == session.isBusy && source.lastError == session.lastError && source.resendAvailableAt == session.resendAvailableAt,
              "The source state mirrors the session")
        check(await source.resend(), "Resend succeeds")
        check(source.phone == "+77000000001" && router.isVerificationCodePresented, "Resend keeps the phone and the code step")
        check(await source.confirm("123456"), "Confirm succeeds")
        check(router.screen == .registration, "Confirm leads to registration")
    }

    @MainActor
    static func main() async {
        let type = CodeVerificationType.createAccount
        check(type.title == Strings.Auth.codeTitle, "createAccount title")
        check(type.subtitle(phone: "+77000000001") == Strings.Auth.codeSubtitle(phone: "+77000000001"), "createAccount subtitle")
        check(type.confirmTitle == Strings.Auth.confirm, "createAccount confirm title")
        check(!type.isDestructive, "createAccount is not destructive")
        check(CodeVerificationType.deleteAccount.isDestructive, "deleteAccount is destructive")

        let state = AppDependencies()
        check(await state.session.requestCode(phone: "+77000000001"), "A mock code request succeeds")
        await drive(state.session, session: state.session, router: state.router)
        print("CodeVerification: type copy and AuthSession source passed")
    }
}
