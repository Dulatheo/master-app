import Foundation

/// The two calls of account deletion. The backend decides whether a code confirms the deletion.
@MainActor
protocol AccountDeletionRepository: AnyObject {
    /// Starts a deletion: a challenge to confirm with a code. A new request voids the earlier one.
    func requestCode() async throws -> CodeChallenge
    /// Deletes the account and all its data. A wrong code or challenge is a 400, too many requests a 429.
    func confirm(challengeId: UUID, code: String) async throws
}

final class BackendAccountDeletionRepository: AccountDeletionRepository {
    private let backend: BackendClient

    init(backend: BackendClient) {
        self.backend = backend
    }

    func requestCode() async throws -> CodeChallenge {
        try await backend.send("account/deletion-code", method: "POST", body: [String: String]())
    }

    func confirm(challengeId: UUID, code: String) async throws {
        let _: EmptyResponse = try await backend.send("account/delete", method: "POST",
            body: ["challengeId": challengeId.uuidString.lowercased(), "code": code])
    }
}
