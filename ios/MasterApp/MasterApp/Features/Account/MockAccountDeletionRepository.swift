import Foundation

/// Account deletion for previews, the mock session and tests: any 6-digit code confirms, like the backend stub.
/// A test sets `requestError` or `confirmError` to make the next calls fail.
final class MockAccountDeletionRepository: AccountDeletionRepository {
    var requestError: Error?
    var confirmError: Error?
    private(set) var requestCount = 0
    private(set) var deletedChallenge: UUID?
    private var lastChallenge: UUID?

    func requestCode() async throws -> CodeChallenge {
        if let requestError { throw requestError }
        requestCount += 1
        let challenge = CodeChallenge(challengeId: UUID(), expiresAt: Date().addingTimeInterval(300), retryAfterSeconds: 60)
        lastChallenge = challenge.challengeId
        return challenge
    }

    func confirm(challengeId: UUID, code: String) async throws {
        if let confirmError { throw confirmError }
        guard challengeId == lastChallenge, code.count == 6, code.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            throw BackendError.server(400, L("account.deleteCodeInvalid"))
        }
        deletedChallenge = challengeId
    }
}
