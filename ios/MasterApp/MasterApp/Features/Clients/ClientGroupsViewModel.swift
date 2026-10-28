import Combine
import Foundation

/// "Группы клиентов": the saved thresholds, an unsaved draft and its live counts.
@MainActor
final class ClientGroupsViewModel: ObservableObject {
    @Published var draft: ClientGroupSettings?
    @Published private(set) var counts: ClientGroupCounts?
    @Published private(set) var loadFailed = false
    private let store: ClientsStore
    private var storeChanges: AnyCancellable?
    /// Bumped by every counts request; only the latest one may show its counts.
    private var countsGeneration = 0

    init(store: ClientsStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var value: ClientGroupSettings { draft ?? store.groups }

    func reload() async {
        countsGeneration += 1
        let generation = countsGeneration
        do {
            let page = try await store.loadGroups(preview: draft)
            guard generation == countsGeneration else { return }
            if draft == nil { counts = page.counts } else if let draft, draft.isValid { counts = page.counts }
            loadFailed = false
        } catch is CancellationError {
        } catch { loadFailed = true }
    }

    /// Live counts: each change previews with the unsaved values. The view restarts this task on every
    /// draft change, so the pause debounces: a cancelled preview sends no request.
    func previewDraft() async {
        guard let draft, draft.isValid else { return }
        countsGeneration += 1
        let generation = countsGeneration
        do { try await Task.sleep(nanoseconds: 250_000_000) } catch { return }
        guard generation == countsGeneration, let page = try? await store.loadGroups(preview: draft),
              generation == countsGeneration, self.draft == draft else { return }
        counts = page.counts
    }

    func save() async -> Bool {
        guard await store.saveGroups(value) else { return false }
        draft = nil
        return true
    }
}
