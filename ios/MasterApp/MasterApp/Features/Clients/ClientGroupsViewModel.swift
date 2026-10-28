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

    init(store: ClientsStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var value: ClientGroupSettings { draft ?? store.groups }

    func reload() async {
        do {
            let page = try await store.loadGroups(preview: draft)
            if draft == nil { counts = page.counts } else if let draft, draft.isValid { counts = page.counts }
            loadFailed = false
        } catch is CancellationError {
        } catch { loadFailed = true }
    }

    /// Live counts: each change previews with the unsaved values.
    func previewDraft() async {
        guard let draft, draft.isValid else { return }
        try? await Task.sleep(nanoseconds: 250_000_000)
        if let page = try? await store.loadGroups(preview: draft) { counts = page.counts }
    }

    func save() async -> Bool {
        guard await store.saveGroups(value) else { return false }
        draft = nil
        return true
    }
}
