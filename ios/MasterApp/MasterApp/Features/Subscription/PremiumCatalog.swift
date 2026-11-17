import Foundation
import StoreKit

/// What a purchase ended with.
enum PremiumPurchaseResult: Equatable {
    case purchased
    /// Waits for approval (Ask to Buy, a bank check): Premium turns on later.
    case pending
    case cancelled
}

/// An App Store purchase as Apple signed it, for the server to check (`POST /v1/subscriptions/apple`).
struct StorePurchase: Encodable, Equatable {
    var signedTransaction: String
    /// Whether it renews, when the store says.
    var signedRenewalInfo: String?
}

/// Hands a purchase to the server. Until it returns, the store keeps the transaction and offers it again.
typealias PurchaseDelivery = @MainActor (StorePurchase) async throws -> Void

/// The store side of Premium: prices, whether the free month is offered, purchase and restore. Every purchase
/// goes to the server through [deliver]; the server alone decides whether the master has Premium.
@MainActor
protocol PremiumCatalog: AnyObject {
    func offers() async throws -> PremiumOffers
    /// Whether this store account still gets the free month: false when no plan has one, nil when the store cannot say.
    func trialEligibility() async -> Bool?
    /// [account] ties the purchase to the master, so the server can match the store's reports to them.
    func purchase(_ period: PremiumPeriod, account: UUID?, deliver: @escaping PurchaseDelivery) async throws -> PremiumPurchaseResult
    /// Asks the store to resend the account's purchases and delivers the running ones.
    func restore(deliver: @escaping PurchaseDelivery) async throws
    /// Delivers what the store still holds: purchases approved later (Ask to Buy), renewals while the app was
    /// closed, and purchases the server has not confirmed yet. Then keeps delivering what arrives until cancelled.
    func listen(deliver: @escaping PurchaseDelivery) -> Task<Void, Never>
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

    func purchase(_ period: PremiumPeriod, account: UUID?, deliver: @escaping PurchaseDelivery) async throws -> PremiumPurchaseResult {
        guard let product = try await load()[period] else { throw MissingProducts() }
        let result = try await product.purchase(options: account.map { [.appAccountToken($0)] } ?? [])
        switch result {
        case .success(let verification):
            guard case .verified = verification else { throw Unverified() }
            do {
                try await Self.hand(verification, to: deliver)
            } catch BackendError.server(let status, let message) where (400..<500).contains(status) && status != 401 {
                throw BackendError.server(status, message)
            } catch {
                // Paid, but the server has not confirmed it yet: it gets the transaction again on the next launch.
                return .pending
            }
            return .purchased
        case .pending: return .pending
        case .userCancelled: return .cancelled
        @unknown default: return .cancelled
        }
    }

    func restore(deliver: @escaping PurchaseDelivery) async throws {
        try await AppStore.sync()
        let ours = Set(PremiumPeriod.allCases.map(\.appleProductID))
        for await verification in Transaction.currentEntitlements {
            guard case .verified(let transaction) = verification, ours.contains(transaction.productID) else { continue }
            try await Self.hand(verification, to: deliver)
        }
    }

    func listen(deliver: @escaping PurchaseDelivery) -> Task<Void, Never> {
        Task { @MainActor in
            for await verification in Transaction.unfinished { try? await Self.hand(verification, to: deliver) }
            for await verification in Transaction.updates { try? await Self.hand(verification, to: deliver) }
        }
    }

    /**
     The server gets the transaction and its renewal info, and only then is the transaction finished: if the server
     cannot be reached, StoreKit offers it again (`Transaction.unfinished`) on the next launch. A purchase the server
     refuses for good (another master's) is finished too, so it is not offered forever.
     */
    private static func hand(_ verification: VerificationResult<Transaction>, to deliver: PurchaseDelivery) async throws {
        guard case .verified(let transaction) = verification,
              PremiumPeriod.allCases.contains(where: { $0.appleProductID == transaction.productID }) else { return }
        let purchase = StorePurchase(signedTransaction: verification.jwsRepresentation, signedRenewalInfo: await renewalInfo(for: transaction))
        do {
            try await deliver(purchase)
        } catch BackendError.server(let status, let message) where (400..<500).contains(status) && status != 401 {
            await transaction.finish()
            throw BackendError.server(status, message)
        }
        await transaction.finish()
    }

    /// The signed renewal info of the subscription [transaction] belongs to.
    private static func renewalInfo(for transaction: Transaction) async -> String? {
        guard let statuses = try? await Product.SubscriptionInfo.status(for: transaction.subscriptionGroupID ?? "") else { return nil }
        for status in statuses {
            guard case .verified(let renewal) = status.renewalInfo, renewal.originalTransactionID == transaction.originalID else { continue }
            return status.renewalInfo.jwsRepresentation
        }
        return nil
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
    /// What a restore finds in the store.
    var owned: [StorePurchase] = []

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

    func purchase(_ period: PremiumPeriod, account: UUID?, deliver: @escaping PurchaseDelivery) async throws -> PremiumPurchaseResult {
        if fails { throw Unavailable() }
        if result == .purchased {
            onPurchase?(period)
            try await deliver(StorePurchase(signedTransaction: "mock.\(period.rawValue)", signedRenewalInfo: nil))
        }
        return result
    }

    func restore(deliver: @escaping PurchaseDelivery) async throws {
        if fails { throw Unavailable() }
        restoreCount += 1
        for purchase in owned { try await deliver(purchase) }
    }

    func listen(deliver: @escaping PurchaseDelivery) -> Task<Void, Never> { Task {} }
}
