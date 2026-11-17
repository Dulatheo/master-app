import Foundation

/// The paywall: store prices, the chosen plan, the open feature row, and purchase and restore.
/// One per presentation.
@MainActor
final class PaywallViewModel: ObservableObject {
    enum Phase: Equatable { case loading, ready, failed }
    enum Busy: Equatable { case buying, restoring }
    /// After a purchase the paywall turns into the success screen (`purchased`); a restore shows a banner
    /// after the paywall closes (`done`) or over it (`notice`).
    enum Outcome: Equatable { case purchased(PremiumSuccess), done(String), notice(String) }

    @Published private(set) var phase: Phase = .loading
    @Published private(set) var offers: PremiumOffers?
    @Published var selected: PremiumPeriod
    @Published private(set) var openFeature: PremiumFeature?
    @Published private(set) var busy: Busy?
    /// A failed purchase or restore, shown as an alert.
    @Published var errorMessage: String?

    let store: SubscriptionStore
    private let now: () -> Date

    init(store: SubscriptionStore, selected: PremiumPeriod = .year, now: @escaping () -> Date = Date.init) {
        self.store = store
        self.selected = selected
        self.now = now
    }

    /// The chosen plan starts with the free month: the account is eligible and the plan has one.
    var offersTrial: Bool { store.offersTrial && (offers?.offer(selected).hasFreeTrial ?? true) }
    var lead: String { store.status == .expired || store.status == .canceled ? Strings.Paywall.leadBack : Strings.Paywall.leadNew }
    var canBuy: Bool { phase == .ready && busy == nil }

    var ctaTitle: String {
        if busy == .buying { return Strings.Paywall.ctaBuying }
        switch phase {
        case .loading: return Strings.Paywall.ctaLoading
        case .failed: return Strings.Paywall.ctaFailed
        case .ready: return offersTrial ? Strings.Paywall.ctaTrial : Strings.Paywall.ctaBuy
        }
    }

    /// "Сегодня — бесплатно. С 16 декабря — 23 900 ₸ в год." or the charge today; empty while prices load.
    var terms: String {
        guard let offers else { return "" }
        let offer = offers.offer(selected)
        let price = selected == .year ? Strings.Paywall.perYear(offer.displayPrice) : Strings.Paywall.perMonth(offer.displayPrice)
        guard offersTrial else { return Strings.Paywall.termsPaid(price) }
        let firstCharge = BookingCalendar.calendar.date(byAdding: .month, value: 1, to: now()) ?? now()
        return Strings.Paywall.termsTrial(from: SubscriptionFormat.shortDate(firstCharge, now: now()), price: price)
    }

    func load() async {
        if offers == nil { phase = .loading }
        if store.plan == nil || store.trialEligibility == nil { await store.load() }
        do {
            offers = try await store.catalog.offers()
            phase = .ready
        } catch is CancellationError {
        } catch {
            if offers == nil { phase = .failed }
        }
    }

    func toggle(_ feature: PremiumFeature) {
        openFeature = openFeature == feature ? nil : feature
    }

    func select(_ period: PremiumPeriod) {
        guard busy == nil else { return }
        selected = period
    }

    /// Buys the chosen plan; on success returns what the success screen shows.
    func purchase() async -> Outcome? {
        guard canBuy, let offers else { return nil }
        let trial = offersTrial, period = selected
        busy = .buying
        defer { busy = nil }
        do {
            switch try await store.purchase(period) {
            case .purchased:
                await store.refresh()
                // Only the server grants Premium: until it reports the plan running, the purchase waits.
                guard store.status?.isRunning == true, let until = store.plan?.expiresAt else {
                    errorMessage = Strings.Paywall.pending
                    return nil
                }
                let price = offers.offer(period).displayPrice
                return .purchased(PremiumSuccess(trial: trial, period: period,
                                                 price: period == .year ? Strings.Paywall.perYear(price) : Strings.Paywall.perMonth(price), until: until))
            case .pending:
                errorMessage = Strings.Paywall.pending
            case .cancelled:
                break
            }
        } catch is CancellationError {
        } catch {
            errorMessage = Self.message(for: error)
        }
        return nil
    }

    /// The server's own reason when it refuses the purchase (another master's), else the general failure.
    private static func message(for error: Error) -> String {
        if case BackendError.server(409, let message) = error { return message }
        return Strings.Paywall.failed
    }

    /// Asks the store for earlier purchases; closes the paywall when Premium is back.
    func restore() async -> Outcome? {
        guard busy == nil else { return nil }
        busy = .restoring
        defer { busy = nil }
        do {
            if try await store.restore() { return .done(Strings.Paywall.restored) }
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = Self.message(for: error)
            return nil
        }
        return .notice(Strings.Paywall.nothingToRestore)
    }
}

/// What the "subscription started" screen shows.
struct PremiumSuccess: Equatable {
    /// The purchase began with the free month.
    var trial: Bool
    var period: PremiumPeriod
    /// "23 900 ₸ в год".
    var price: String
    /// When the free month or the paid period ends: the first or next charge.
    var until: Date
}
