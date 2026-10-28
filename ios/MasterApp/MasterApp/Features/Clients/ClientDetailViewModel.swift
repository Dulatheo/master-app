import Combine
import Foundation

/// One client's card: the live roster row, its totals, and the client's own saves.
/// The visit history and booking actions still come from AppState.
@MainActor
final class ClientDetailViewModel: ObservableObject {
    let store: ClientsStore
    private let initialClient: Client
    private var storeChanges: AnyCancellable?

    init(client: Client, store: ClientsStore) {
        initialClient = client
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// The roster's current row, so a save or refresh shows up immediately.
    var client: Client { store.clients.first { $0.id == initialClient.id } ?? initialClient }
    var card: ClientCardPage? { store.card?.client.id == client.id ? store.card : nil }
    /// Edits need the server; the mock session only shows the card.
    var canEdit: Bool { store.isRemote }
    var note: String { (card?.client.note ?? client.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    func loadCard() async { await store.loadCard(client.id) }

    func setBlocked(_ blocked: Bool) async -> Bool { await store.setBlocked(client, blocked) }

    func saveNote(_ text: String) async -> Bool {
        await store.update(client, name: client.name, phone: client.phone, note: text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func saveDetails(name: String, phone: String, note: String) async -> Bool {
        await store.update(client, name: name.trimmingCharacters(in: .whitespacesAndNewlines), phone: BackendContact.normalizedPhone(phone),
                           note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    func saveDiscount(_ discount: ClientDiscount?) async -> Bool { await store.setDiscount(client, discount) }
}
