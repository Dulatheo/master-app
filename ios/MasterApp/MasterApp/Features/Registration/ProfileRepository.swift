import Foundation

/// The master's profile in feature terms. A save is a preview (which clients the address change touches)
/// followed by the confirmed write; callers wrap the write in `RequestCoordinator.write`.
@MainActor
protocol ProfileRepository: AnyObject {
    /// Checks a profile and lists the clients whose bookings an address change would affect.
    func preview(_ body: BackendProfile) async throws -> AddressPreview
    /// Saves the profile confirmed by the preview's [token].
    func save(_ body: BackendProfile, token: String) async throws -> SavedProfile
}

final class BackendProfileRepository: ProfileRepository {
    private let backend: BackendClient

    init(backend: BackendClient) {
        self.backend = backend
    }

    func preview(_ body: BackendProfile) async throws -> AddressPreview {
        try await backend.send("profile/preview", method: "POST", body: body)
    }

    func save(_ body: BackendProfile, token: String) async throws -> SavedProfile {
        try await backend.send("profile?confirmationToken=\(token)", method: "PUT", body: body)
    }
}
