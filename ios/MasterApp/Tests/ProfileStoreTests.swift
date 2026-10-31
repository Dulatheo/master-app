import Foundation

/// Host-side checks of the profile save's address decision: sign-out rejects a save that waits for
/// it, so the save never submits the previous account's profile under the next session.
@main
struct ProfileStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    /// A server whose preview always lists an affected client; it counts the saves.
    final class AffectedRepository: ProfileRepository {
        var saves = 0

        func preview(_ body: BackendProfile) async throws -> AddressPreview {
            let impact = AddressImpact(id: UUID(), clientId: UUID(), clientName: "Айгерим", start: Date(), oldWorkplace: nil, newWorkplace: nil)
            return AddressPreview(token: "preview", affected: [impact])
        }

        func save(_ body: BackendProfile, token: String) async throws -> SavedProfile {
            saves += 1
            return SavedProfile(profile: body)
        }
    }

    /// Runs every request at once and never fails.
    final class ImmediateRequests: RequestCoordinator {
        var isBusy = false
        func hold<T>(_ work: () async throws -> T) async throws -> T { try await work() }
        func read<T: Decodable>(_ path: String) async throws -> T { throw CancellationError() }
        func write(_ work: () async throws -> Void) async -> Bool { (try? await work()) != nil }
        func refreshAfterSave() async {}
        func report(_ error: Error) {}
    }

    @MainActor
    private static func waitForAlert(_ profile: ProfileStore) async throws {
        for _ in 0..<100 where profile.pendingAddressChange == nil { try await Task.sleep(nanoseconds: 10_000_000) }
    }

    @MainActor
    static func main() async throws {
        let repository = AffectedRepository()
        let requests = ImmediateRequests()
        let profile = ProfileStore(repository: repository, requests: requests, isRemote: true)

        // Sign-out while the address alert is open: the save is cancelled and nothing is sent.
        let pending = Task { await profile.save(RegistrationDraft()) }
        try await waitForAlert(profile)
        check(profile.pendingAddressChange != nil, "An affected client asks for the address decision")
        profile.reset()
        check(profile.pendingAddressChange == nil, "Sign-out closes the address alert")
        let saved = await pending.value
        check(!saved && profile.profileSaveCancelled && repository.saves == 0, "Sign-out rejects the waiting save")

        // Sign-out before the delayed alert appears: no stale alert shows afterwards.
        let early = Task { await profile.save(RegistrationDraft()) }
        // The preview answers at once; the alert waits 50 ms, so sign-out lands in between.
        try await Task.sleep(nanoseconds: 10_000_000)
        check(profile.pendingAddressChange == nil, "The alert has not shown yet")
        profile.reset()
        check(await early.value == false, "Sign-out rejects a save before its alert shows")
        try await Task.sleep(nanoseconds: 150_000_000)
        check(profile.pendingAddressChange == nil && repository.saves == 0, "No stale alert shows after sign-out")

        // The next save still asks and goes through once confirmed.
        let next = Task { await profile.save(RegistrationDraft()) }
        try await waitForAlert(profile)
        profile.resolveAddressChange(true)
        check(await next.value && repository.saves == 1, "A later save is confirmed and sent")

        print("ProfileStoreTests passed")
    }
}
