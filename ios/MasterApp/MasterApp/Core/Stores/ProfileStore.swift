import Foundation

/// The master's profile: the draft every Registration step and the settings sheets edit, the
/// sign-in phone, and the profile save with its address-change decision. Schedule and New appointment
/// read the working hours, places and service catalog from here.
@MainActor
final class ProfileStore: ObservableObject {
    struct PendingAddressChange: Identifiable {
        let id = UUID()
        let preview: AddressPreview
    }

    /// Everything typed/picked across all Registration steps. One shared struct instead of scattered
    /// per-step @State, so no step's data is lost as the pager moves on.
    @Published var draft = RegistrationDraft()
    /// The master's sign-in number, shown read-only in the profile.
    @Published private(set) var masterPhone = ""
    @Published var pendingAddressChange: PendingAddressChange?
    private(set) var profileSaveCancelled = false

    /// False in previews and the mock session: a save only assigns the draft.
    let isRemote: Bool
    private let repository: ProfileRepository
    private unowned let requests: RequestCoordinator
    private var addressDecision: CheckedContinuation<Bool, Never>?
    /// Counts address decisions, so a delayed alert for one that sign-out rejected never shows.
    private var addressDecisionID = 0

    init(repository: ProfileRepository, requests: RequestCoordinator, isRemote: Bool) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
    }

    // MARK: Server profile

    /// A verified code: the profile replaces the draft, built from a fresh one. The phone waits for Home.
    func takeVerified(_ profile: BackendProfile?) {
        if let profile { draft = profile.applying(to: RegistrationDraft()) }
    }

    /// A Home response: the phone and the profile on top of the current draft, which keeps its local-only fields.
    func applyHome(_ master: BackendMaster) {
        masterPhone = master.phone
        if let profile = master.profile { draft = profile.applying(to: draft) }
    }

    /// The settings copy shows the same read-only phone row as the source.
    func adoptPhone(from other: ProfileStore) {
        masterPhone = other.masterPhone
    }

    /// Sign-out. A save waiting for the address decision is rejected, so it never submits this
    /// account's profile under the next session.
    func reset() {
        addressDecisionID += 1
        resolveAddressChange(false)
        masterPhone = ""
        draft = RegistrationDraft()
    }

    // MARK: Save

    func resolveAddressChange(_ confirmed: Bool) {
        pendingAddressChange = nil
        addressDecision?.resume(returning: confirmed)
        addressDecision = nil
    }

    @discardableResult
    func save(_ draft: RegistrationDraft) async -> Bool {
        guard isRemote else { self.draft = draft; return true }
        guard !requests.isBusy, addressDecision == nil else { return false }
        profileSaveCancelled = false
        do {
            let (body, preview) = try await requests.hold { () async throws -> (BackendProfile, AddressPreview) in
                let body = try BackendProfile(draft)
                return (body, try await repository.preview(body))
            }
            if !preview.affected.isEmpty {
                let confirmed = await withCheckedContinuation { continuation in
                    addressDecision = continuation
                    addressDecisionID += 1
                    let decision = addressDecisionID
                    // RootView disables presented UI while busy. Allow that
                    // environment to re-enable before creating the alert, or
                    // UIKit keeps its actions disabled. Reserve the decision
                    // first so another save cannot start during this pause.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        guard decision == addressDecisionID, addressDecision != nil else { return }
                        pendingAddressChange = PendingAddressChange(preview: preview)
                    }
                }
                if !confirmed { profileSaveCancelled = true; return false }
            }
            return await requests.write {
                let result = try await self.repository.save(body, token: preview.token)
                self.draft = result.profile.applying(to: draft)
                await self.requests.refreshAfterSave()
            }
        } catch {
            requests.report(error)
            return false
        }
    }
}
