import Foundation
import Combine

/// The code step of account deletion: the challenge, the resend timer and the confirm. It is the
/// `CodeVerificationSource` of `VerificationCodeStepView(type: .deleteAccount)`. A wrong code or too
/// many requests leave the master signed in; only a confirmed deletion ends the session.
@MainActor
final class AccountDeletionViewModel: ObservableObject, CodeVerificationSource {
    let phone: String
    @Published private(set) var resendAvailableAt = Date.distantPast
    @Published private(set) var isBusy = false
    @Published private(set) var lastError: String?
    private var challenge: CodeChallenge?
    private let repository: AccountDeletionRepository
    private unowned let requests: RequestCoordinator
    private let onDeleted: () -> Void

    /// `onDeleted` ends the local session; the server session is already gone.
    init(phone: String, repository: AccountDeletionRepository, requests: RequestCoordinator, onDeleted: @escaping () -> Void) {
        self.phone = phone
        self.repository = repository
        self.requests = requests
        self.onDeleted = onDeleted
    }

    /// A ViewModel over the real backend, or over the mock repository without one.
    static func make(_ dependencies: AppDependencies) -> AccountDeletionViewModel {
        let session = dependencies.session
        let repository: AccountDeletionRepository = session.backend.map { BackendAccountDeletionRepository(backend: $0) }
            ?? MockAccountDeletionRepository()
        return AccountDeletionViewModel(phone: dependencies.profile.masterPhone, repository: repository, requests: session,
                                        onDeleted: { [weak session] in session?.endAfterAccountDeletion() })
    }

    /// Asks for a code: the first one, or a new one after the wait. On failure `lastError` says why.
    func requestCode() async -> Bool {
        await run { [self] in
            let challenge = try await repository.requestCode()
            self.challenge = challenge
            resendAvailableAt = Date().addingTimeInterval(Double(challenge.retryAfterSeconds))
        }
    }

    func resend() async -> Bool { await requestCode() }

    func confirm(_ code: String) async -> Bool {
        guard let challenge else {
            lastError = L("backend.requestCodeAgain")
            return false
        }
        return await run { [self] in
            try await repository.confirm(challengeId: challenge.challengeId, code: code)
            onDeleted()
        }
    }

    private func run(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        lastError = nil
        defer { isBusy = false }
        let done = await requests.write {
            do { try await work() } catch {
                self.lastError = error.localizedDescription
                throw error
            }
        }
        if !done && lastError == nil { lastError = L("backend.requestFailed") }
        return done
    }
}
