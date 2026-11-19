import Foundation

/// The notification toggles of the settings sheet: which events push to the master's phones.
/// The server keeps them (`push-settings`); all are on until the master turns one off.
@MainActor
final class NotificationPreferences: ObservableObject {
    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true
    @Published var notifyConfirmations = true
    /// True once the server's values arrived for this session.
    @Published private(set) var isLoaded = false
    private let repository: PushRepository
    private unowned let requests: RequestCoordinator

    init(repository: PushRepository, requests: RequestCoordinator) {
        self.repository = repository
        self.requests = requests
    }

    var settings: PushSettings {
        PushSettings(bookingRequests: notifyBookingRequests, cancellations: notifyCancellations, confirmations: notifyConfirmations)
    }

    /// Reads the server's values. A failure keeps the current ones; the sheet still opens.
    func load() async {
        guard let loaded = try? await repository.settings() else { return }
        apply(loaded)
    }

    /// Saves the toggles. False when the save failed; the error is in the shared alert.
    func save(_ settings: PushSettings) async -> Bool {
        await requests.write {
            let saved = try await self.repository.saveSettings(settings)
            self.apply(saved)
        }
    }

    /// The settings sheet's copy takes the values it edits.
    func adopt(from source: NotificationPreferences) {
        notifyBookingRequests = source.notifyBookingRequests
        notifyCancellations = source.notifyCancellations
        notifyConfirmations = source.notifyConfirmations
        isLoaded = source.isLoaded
    }

    func reset() {
        notifyBookingRequests = true
        notifyCancellations = true
        notifyConfirmations = true
        isLoaded = false
    }

    private func apply(_ settings: PushSettings) {
        notifyBookingRequests = settings.bookingRequests
        notifyCancellations = settings.cancellations
        notifyConfirmations = settings.confirmations
        isLoaded = true
    }
}
