import Foundation
import StoreKit

/// What a purchase ended with.
enum PremiumPurchaseResult: Equatable {
    case purchased
    /// Waits for approval (Ask to Buy, a bank check): Premium turns on later.
    case pending
    case cancelled
}

/// The store side of Premium: prices, whether the free month is offered, purchase and restore.
/// The server still decides whether the master has Premium.
@MainActor
protocol PremiumCatalog: AnyObject {
    func offers() async throws -> PremiumOffers
    /// Whether this store account still gets the free month: false when no plan has one, nil when the store cannot say.
    func trialEligibility() async -> Bool?
    /// [account] ties the purchase to the master, so the server can match the store's reports to them.
    func purchase(_ period: PremiumPeriod, account: UUID?) async throws -> PremiumPurchaseResult
    /// Asks the store to resend the account's purchases.
    func restore() async throws
}

/// The App Store through StoreKit 2.
final class StoreKitPremiumCatalog: PremiumCatalog {
    struct MissingProducts: Error {}
    struct Unverified: Error {}

    private var products: [PremiumPeriod: Product] = [:]

    private func load() async throws -> [PremiumPeriod: Product] {
        if products.count == PremiumPeriod.allCases.count { return products }
        let found = try await Product.products(for: PremiumPeriod.allCases.map(\.appleProductID))
        var byPeriod: [PremiumPeriod: Product] = [:]
        for period in PremiumPeriod.allCases { byPeriod[period] = found.first { $0.id == period.appleProductID } }
        guard byPeriod.count == PremiumPeriod.allCases.count else { throw MissingProducts() }
        products = byPeriod
        return byPeriod
    }

    func offers() async throws -> PremiumOffers {
        let products = try await load()
        func offer(_ period: PremiumPeriod) -> PremiumOffer {
            let product = products[period]!
            let style = product.priceFormatStyle.precision(.fractionLength(0...2))
            return PremiumOffer(period: period, price: product.price, hasFreeTrial: product.subscription?.introductoryOffer?.paymentMode == .freeTrial,
                                format: { $0.formatted(style) })
        }
        return PremiumOffers(month: offer(.month), year: offer(.year))
    }

    func trialEligibility() async -> Bool? {
        guard let products = try? await load() else { return nil }
        // Both plans are one subscription group: the free month is offered once per Apple ID across it.
        let withTrial = products.values.filter { $0.subscription?.introductoryOffer?.paymentMode == .freeTrial }
        guard let subscription = withTrial.first?.subscription else { return false }
        return await subscription.isEligibleForIntroOffer
    }

    func purchase(_ period: PremiumPeriod, account: UUID?) async throws -> PremiumPurchaseResult {
        guard let product = try await load()[period] else { throw MissingProducts() }
        let result = try await product.purchase(options: account.map { [.appAccountToken($0)] } ?? [])
        switch result {
        case .success(let verification):
            guard case .verified = verification else { throw Unverified() }
            // The transaction stays unfinished until the server has it: StoreKit redelivers it until then.
            return .purchased
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func restore() async throws {
        try await AppStore.sync()
    }
}

/// Fixed prices in tenge for previews, tests and the mock session.
final class MockPremiumCatalog: PremiumCatalog {
    struct Unavailable: Error {}

    var fails = false
    var eligible: Bool? = true
    var result: PremiumPurchaseResult = .purchased
    /// Called on a purchase, so a test or the mock session can turn Premium on.
    var onPurchase: ((PremiumPeriod) -> Void)?
    private(set) var restoreCount = 0

    static func tenge(_ amount: Decimal) -> String {
        amount.formatted(.currency(code: "KZT").precision(.fractionLength(0)).locale(Locale(identifier: "ru_KZ")))
    }

    static let offers = PremiumOffers(
        month: PremiumOffer(period: .month, price: 2_990, hasFreeTrial: true, format: tenge),
        year: PremiumOffer(period: .year, price: 23_900, hasFreeTrial: true, format: tenge))

    /// Which plans have the free month.
    var freeTrial: Set<PremiumPeriod> = [.month, .year]

    func offers() async throws -> PremiumOffers {
        if fails { throw Unavailable() }
        var offers = Self.offers
        offers.month.hasFreeTrial = freeTrial.contains(.month)
        offers.year.hasFreeTrial = freeTrial.contains(.year)
        return offers
    }

    func trialEligibility() async -> Bool? { eligible }

    func purchase(_ period: PremiumPeriod, account: UUID?) async throws -> PremiumPurchaseResult {
        if fails { throw Unavailable() }
        if result == .purchased { onPurchase?(period) }
        return result
    }

    func restore() async throws {
        if fails { throw Unavailable() }
        restoreCount += 1
    }
}
