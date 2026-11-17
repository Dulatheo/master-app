import Foundation

/// The master's Jazu Premium plan, shared by the More row, the Subscription screen, the paywall and the
/// locked report. Store prices are read by the paywall itself; this holds what decides the copy.
@MainActor
final class SubscriptionStore: ObservableObject {
    enum Phase: Equatable { case idle, loading, loaded, failed }

    @Published private(set) var plan: SubscriptionPlan?
    @Published private(set) var phase: Phase = .idle
    /// Whether the store account still gets the free month; nil until the store answers.
    @Published private(set) var trialEligibility: Bool?

    let catalog: PremiumCatalog
    private let repository: SubscriptionRepository
    /// The signed-in master, to tie a purchase to them.
    let account: () -> UUID?

    init(repository: SubscriptionRepository, catalog: PremiumCatalog, account: @escaping () -> UUID? = { nil }) {
        self.repository = repository
        self.catalog = catalog
        self.account = account
    }

    var status: SubscriptionStatus? { plan?.status }

    /// The paywall offers the free month: the store's answer, or, until it gives one, only to a master who never subscribed.
    var offersTrial: Bool { trialEligibility ?? (status == .free) }

    func load() async {
        if plan == nil { phase = .loading }
        do {
            plan = try await repository.plan()
            phase = .loaded
        } catch is CancellationError {
            if plan == nil { phase = .idle }
        } catch {
            // A refresh that fails keeps the plan on screen.
            if plan == nil { phase = .failed }
        }
        if trialEligibility == nil { trialEligibility = await catalog.trialEligibility() }
    }

    /// After a purchase or a restore: the server's plan, which only the server may change.
    func refresh() async {
        trialEligibility = nil
        await load()
    }

    /// Asks the store to resend this account's purchases, then reads the plan again. True when Premium runs.
    func restore() async throws -> Bool {
        try await catalog.restore()
        await refresh()
        return status?.isRunning == true
    }

    func reset() {
        plan = nil
        phase = .idle
        trialEligibility = nil
    }
}
