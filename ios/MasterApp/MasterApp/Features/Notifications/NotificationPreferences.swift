import Foundation

/// The notification toggles of the settings sheet. They are kept on the device only.
@MainActor
final class NotificationPreferences: ObservableObject {
    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true

    func reset() {
        notifyBookingRequests = true
        notifyCancellations = true
    }
}
