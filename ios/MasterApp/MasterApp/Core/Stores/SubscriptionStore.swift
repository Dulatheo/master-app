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
    private var listener: Task<Void, Never>?

    init(repository: SubscriptionRepository, catalog: PremiumCatalog, account: @escaping () -> UUID? = { nil }) {
        self.repository = repository
        self.catalog = catalog
        self.account = account
    }

    deinit { listener?.cancel() }

    /// Hands the server what the store holds or sends later (renewals, approved purchases). Starts with the first
    /// load of a session, when a master is signed in to deliver to.
    private func startListening() {
        guard listener == nil else { return }
        listener = catalog.listen { [weak self] purchase in try await self?.deliver(purchase) }
    }

    /// The server checks a store purchase and answers with the plan it grants.
    func deliver(_ purchase: StorePurchase) async throws {
        plan = try await repository.apple(purchase)
        phase = .loaded
    }

    /// Buys [period] on the store and hands the purchase to the server.
    func purchase(_ period: PremiumPeriod) async throws -> PremiumPurchaseResult {
        try await catalog.purchase(period, account: account()) { [weak self] purchase in try await self?.deliver(purchase) }
    }

    var status: SubscriptionStatus? { plan?.status }

    /// Premium features are off, so their entry points open the paywall instead of a request the server refuses.
    /// A plan not loaded yet counts as open: the server still decides.
    var isLocked: Bool { status?.isLocked == true }

    /// The paywall offers the free month: the store's answer, or, until it gives one, only to a master who never subscribed.
    var offersTrial: Bool { trialEligibility ?? (status == .free) }

    func load() async {
        startListening()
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

    /// Asks the store for this account's purchases and hands the running ones to the server, then reads the plan
    /// again. True when Premium runs.
    func restore() async throws -> Bool {
        try await catalog.restore { [weak self] purchase in try await self?.deliver(purchase) }
        await refresh()
        return status?.isRunning == true
    }

    func reset() {
        listener?.cancel()
        listener = nil
        plan = nil
        phase = .idle
        trialEligibility = nil
    }
}
