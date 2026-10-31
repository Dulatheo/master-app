import Foundation

/// Previews and the mock session. `ProfileStore` assigns the draft locally and never calls it;
/// it answers as a server that accepts everything.
final class MockProfileRepository: ProfileRepository {
    func preview(_ body: BackendProfile) async throws -> AddressPreview {
        AddressPreview(token: "", affected: [])
    }

    func save(_ body: BackendProfile, token: String) async throws -> SavedProfile {
        SavedProfile(profile: body)
    }
}
