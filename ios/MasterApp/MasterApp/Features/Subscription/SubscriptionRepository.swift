import Foundation

/// The master's plan in feature terms.
@MainActor
protocol SubscriptionRepository: AnyObject {
    func plan() async throws -> SubscriptionPlan
}

final class BackendSubscriptionRepository: SubscriptionRepository {
    private unowned let requests: RequestCoordinator

    init(requests: RequestCoordinator) {
        self.requests = requests
    }

    func plan() async throws -> SubscriptionPlan {
        try await requests.read("subscription")
    }
}

/// An in-memory plan for previews, tests and the mock session.
final class MockSubscriptionRepository: SubscriptionRepository {
    struct Unavailable: Error {}

    var current: SubscriptionPlan
    var fails = false

    init(plan: SubscriptionPlan = .free) {
        current = plan
    }

    func plan() async throws -> SubscriptionPlan {
        if fails { throw Unavailable() }
        return current
    }
}
