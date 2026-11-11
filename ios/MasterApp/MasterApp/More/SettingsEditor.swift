import Combine
import Foundation

/// The settings sheet's isolated copy of the state. Cancel discards its edits; Save commits them once
/// to the source. The copy has its own session and booking-settings store, so what it saves on the
/// way (custom services) is handed back when the sheet closes.
@MainActor
final class SettingsEditor: ObservableObject {
    let source: AppDependencies
    let copy: AppDependencies
    private var changes: [AnyCancellable] = []
    private let sessionEpoch: Int

    init(source: AppDependencies) {
        self.source = source
        sessionEpoch = source.session.sessionEpoch
        let copy = AppDependencies(backend: source.session.backend)
        copy.profile.draft = source.profile.draft
        copy.notificationPreferences.notifyBookingRequests = source.notificationPreferences.notifyBookingRequests
        copy.notificationPreferences.notifyCancellations = source.notificationPreferences.notifyCancellations
        copy.bookingSettingsStore.adoptCustomServices(from: source.bookingSettingsStore)
        copy.profile.adoptPhone(from: source.profile)
        self.copy = copy
        // The sheet reads both sides, so a change on either redraws it.
        let publishers: [ObservableObjectPublisher] = [
            source.profile.objectWillChange, source.session.objectWillChange, source.notificationPreferences.objectWillChange,
            source.bookingSettingsStore.objectWillChange, source.newAppointmentStore.objectWillChange,
            source.clientsStore.objectWillChange, copy.profile.objectWillChange, copy.notificationPreferences.objectWillChange,
        ]
        changes = publishers.map { publisher in publisher.sink { [weak self] _ in self?.objectWillChange.send() } }
    }

    /// Settings edit an isolated copy of the state; custom services are saved
    /// immediately, so the copy hands its list back when it closes.
    /// Nothing is handed back after the session ended (sign-out, account deletion): the copy belongs
    /// to the old master and must not refill the cleared stores.
    func adoptBack() {
        guard source.session.sessionEpoch == sessionEpoch else { return }
        source.bookingSettingsStore.adoptCustomServices(from: copy.bookingSettingsStore)
        source.profile.adoptPhone(from: copy.profile) // Read-only phone row in the profile editor.
    }
}
