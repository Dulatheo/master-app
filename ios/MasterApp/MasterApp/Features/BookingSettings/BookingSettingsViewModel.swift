import Combine
import Foundation

/// The booking settings screen: the three switches and their saves.
@MainActor
final class BookingSettingsViewModel: ObservableObject {
    private let store: BookingSettingsStore
    private var storeChanges: AnyCancellable?

    init(store: BookingSettingsStore) {
        self.store = store
        storeChanges = store.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var enabled: Bool { store.bookingPage?.enabled == true }
    var autoConfirm: Bool { store.bookingPage?.autoConfirm ?? false }
    var clientsOnly: Bool { store.bookingPage?.clientsOnly ?? false }

    /// The mock session has nothing to save, so the switches stay off.
    var canEdit: Bool { store.isRemote }

    func setEnabled(_ value: Bool) async -> Bool { await store.setEnabled(value) }

    func setAutoConfirm(_ value: Bool) async -> Bool { await store.setAutoConfirm(value) }

    func setClientsOnly(_ value: Bool) async -> Bool { await store.setClientsOnly(value) }
}
