import Foundation

/// The master's plan in feature terms.
@MainActor
protocol SubscriptionRepository: AnyObject {
    func plan() async throws -> SubscriptionPlan
    /// Hands the server an App Store purchase Apple signed; the server checks it and answers with the plan.
    func apple(_ purchase: StorePurchase) async throws -> SubscriptionPlan
}

final class BackendSubscriptionRepository: SubscriptionRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func plan() async throws -> SubscriptionPlan {
        try await requests.read("subscription")
    }

    func apple(_ purchase: StorePurchase) async throws -> SubscriptionPlan {
        try await backend.send("subscriptions/apple", method: "POST", body: purchase)
    }
}

/// An in-memory plan for previews, tests and the mock session.
final class MockSubscriptionRepository: SubscriptionRepository {
    struct Unavailable: Error {}

    var current: SubscriptionPlan
    var fails = false
    /// What a reported purchase turns the plan into; nil keeps it.
    var afterPurchase: SubscriptionPlan?
    /// Thrown when a purchase is reported, as the server refusing it.
    var refusal: Error?
    private(set) var reported: [StorePurchase] = []

    init(plan: SubscriptionPlan = .free) {
        current = plan
    }

    func plan() async throws -> SubscriptionPlan {
        if fails { throw Unavailable() }
        return current
    }

    func apple(_ purchase: StorePurchase) async throws -> SubscriptionPlan {
        if fails { throw Unavailable() }
        if let refusal { throw refusal }
        reported.append(purchase)
        if let afterPurchase { current = afterPurchase }
        return current
    }
}
