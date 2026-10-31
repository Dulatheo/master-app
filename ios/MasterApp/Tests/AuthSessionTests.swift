import Foundation

/// The session in mock mode (no backend): sign-in steps, sign-out and the profile save
/// change the in-memory state only, and send nothing.
@main
struct AuthSessionTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    static func main() async {
        let state = AppDependencies()
        let session = state.session
        check(!session.usesBackend && !session.isRestoringSession && !session.isBusy && session.lastError == nil, "A mock session starts idle and signed out")
        check(state.router.screen == .auth && !state.router.isVerificationCodePresented, "A mock session starts on phone entry")

        check(await session.requestCode(phone: "+77000000001"), "A mock code request succeeds")
        check(session.authPhone == "+77000000001" && state.router.isVerificationCodePresented && !session.isBusy, "The code step opens with the phone, without the busy lock")

        check(await session.verifyCode("123456"), "A mock code is accepted")
        check(state.router.screen == .registration, "A mock sign-in leads to registration")

        check(await session.refreshWorkspace() && session.syncWarning == nil, "A mock refresh succeeds and warns about nothing")

        var draft = RegistrationDraft()
        draft.firstName = "Mock"
        check(await state.profile.save(draft), "A mock profile save succeeds")
        check(state.profile.draft.firstName == "Mock" && !session.isBusy && session.lastError == nil, "A mock profile save assigns the draft without the busy lock or an error")

        state.notificationPreferences.notifyCancellations = false
        state.router.go(to: .more)
        check(await session.signOut(), "A mock sign-out succeeds")
        check(state.router.screen == .auth && !state.router.isVerificationCodePresented && state.profile.draft.firstName.isEmpty && state.notificationPreferences.notifyCancellations,
              "Sign-out returns to phone entry and clears the draft")
        print("AuthSession: mock sign-in, refresh, profile save and sign-out passed")
    }
}
