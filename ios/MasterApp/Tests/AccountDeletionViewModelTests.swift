import Foundation

/// `AccountDeletionViewModel` over the mock repository and the mock session: a confirmed deletion signs
/// out locally; a wrong code (400) and too many code requests (429) leave the master signed in.
@main
struct AccountDeletionViewModelTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    private static func make(_ state: AppDependencies, _ repository: MockAccountDeletionRepository) -> AccountDeletionViewModel {
        state.router.screen = .home
        return AccountDeletionViewModel(phone: "+77000000001", repository: repository, requests: state.session,
                                        onDeleted: { [weak session = state.session] in session?.endAfterAccountDeletion() })
    }

    @MainActor
    static func main() async {
        // Success: the code is requested, any 6-digit code deletes, the session ends.
        var state = AppDependencies()
        var repository = MockAccountDeletionRepository()
        var model = make(state, repository)
        check(model.phone == "+77000000001", "The source phone is the master's phone")
        check(await model.requestCode(), "A code request succeeds")
        check(repository.requestCount == 1 && model.resendAvailableAt > Date().addingTimeInterval(50), "The resend waits retryAfterSeconds")
        check(!model.isBusy && model.lastError == nil, "No busy flag or error after a request")
        // The Profile sheet's editor holds a copy of the master's custom services.
        let editor = SettingsEditor(source: state)
        _ = await editor.copy.bookingSettingsStore.addCustomService(named: "wax")
        check(await model.confirm("123456"), "Confirm with a 6-digit code succeeds")
        check(repository.deletedChallenge != nil, "The challenge was confirmed")
        check(state.router.screen == .auth && !state.session.isBusy, "A confirmed deletion leads to the sign-in screen")
        // The sheet closes with the root switch; its dismissal must not refill the cleared stores.
        editor.adoptBack()
        check(state.bookingSettingsStore.customServices.isEmpty, "Dismissing the editor after deletion does not restore the custom services")

        // A wrong code (400) keeps the session and the error is shown.
        state = AppDependencies()
        repository = MockAccountDeletionRepository()
        model = make(state, repository)
        check(await model.requestCode(), "A code request succeeds")
        repository.confirmError = BackendError.server(400, "Wrong code")
        check(!(await model.confirm("000000")), "A wrong code fails")
        check(model.lastError == "Wrong code" && !model.isBusy, "The wrong code error is kept for the screen")
        check(state.router.screen == .home && repository.deletedChallenge == nil, "A wrong code does not sign out")
        repository.confirmError = nil
        check(!(await model.confirm("12ab56")), "A malformed code is rejected by the mock")
        check(state.router.screen == .home, "A malformed code does not sign out")
        check(await model.confirm("654321"), "A retry with a valid code succeeds")
        check(state.router.screen == .auth, "The retry signs out")

        // Too many code requests (429): on the first request and on a resend.
        state = AppDependencies()
        repository = MockAccountDeletionRepository()
        model = make(state, repository)
        repository.requestError = BackendError.server(429, "Too many requests")
        check(!(await model.requestCode()), "A rate-limited request fails")
        check(model.lastError == "Too many requests" && state.router.screen == .home, "429 shows the error and keeps the session")
        check(!(await model.confirm("123456")), "Confirm without a challenge fails")
        check(model.lastError != nil && state.router.screen == .home, "Confirm without a challenge keeps the session")
        repository.requestError = nil
        check(await model.resend(), "A resend after the limit succeeds")
        check(model.lastError == nil, "A successful resend clears the error")
        repository.requestError = BackendError.server(429, "Too many requests")
        check(!(await model.resend()) && state.router.screen == .home, "A rate-limited resend keeps the session")

        print("AccountDeletionViewModel: success signs out; 400 and 429 keep the session passed")
    }
}
