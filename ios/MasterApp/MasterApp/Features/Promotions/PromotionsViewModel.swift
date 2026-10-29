import Combine
import Foundation

/// Promotions and their editor: the promotions by status, and every save.
@MainActor
final class PromotionsViewModel: ObservableObject {
    private let store: PromotionsStore
    private var storeChanges: AnyCancellable?

    init(store: PromotionsStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var isEmpty: Bool { store.promotions.isEmpty }

    /// The promotions in [status] against the server's today, earliest start first.
    func items(_ status: Promotion.Status) -> [Promotion] {
        store.promotions.filter { $0.status(today: store.today) == status }.sorted { $0.startsOn < $1.startsOn }
    }

    func status(of promotion: Promotion) -> Promotion.Status { promotion.status(today: store.today) }

    func load() async { await store.load() }

    func save(id: UUID?, _ input: PromotionInput) async -> Bool { await store.save(id: id, input) }

    func stop(_ id: UUID) async -> Bool { await store.stop(id) }

    func delete(_ id: UUID) async -> Bool { await store.delete(id) }
}
