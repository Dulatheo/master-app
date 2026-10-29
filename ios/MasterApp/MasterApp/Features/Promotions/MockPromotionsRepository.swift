import Foundation

/// In-memory promotions for previews and the mock session: writes change only this session.
final class MockPromotionsRepository: PromotionsRepository {
    struct Missing: Error {}

    private var promotions: [Promotion] = []

    /// The mock session never loads: the store skips `list` when it is not remote.
    func list() async throws -> PromotionsPage {
        PromotionsPage(items: promotions, today: BackendDate.day(Date()))
    }

    func save(id: UUID?, _ input: PromotionInput) async throws -> Promotion {
        let saved = Promotion(id: id ?? UUID(), name: input.name, kind: input.kind, value: input.value,
                              startsOn: input.startsOn, endsOn: input.endsOn, stopped: false)
        promotions.removeAll { $0.id == saved.id }
        promotions.append(saved)
        return saved
    }

    func stop(_ id: UUID) async throws -> Promotion {
        guard let index = promotions.firstIndex(where: { $0.id == id }) else { throw Missing() }
        promotions[index].stopped = true
        return promotions[index]
    }

    func delete(_ id: UUID) async throws {
        promotions.removeAll { $0.id == id }
    }
}
