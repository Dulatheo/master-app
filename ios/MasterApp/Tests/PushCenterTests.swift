import Foundation

/// Host-side checks of the push pieces that need no system permission: the payload a tap carries,
/// the "notifications are off" banner's one-month snooze kept on the phone, and the server-backed
/// notification toggles over the mock repository.
@main
struct PushCenterTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private final class MemorySession: SessionStore {
        var value: StoredSession?
        func read() throws -> StoredSession? { value }
        func write(_ session: StoredSession) throws { value = session }
        func clear() throws { value = nil }
    }

    /// A server whose device requests wait until the test lets them answer.
    @MainActor
    private final class HeldDevices: PushRepository {
        var calls: [String] = []
        private var held: [CheckedContinuation<Void, Never>] = []
        var waiting: Int { held.count }
        func release() { if !held.isEmpty { held.removeFirst().resume() } }
        private func hold(_ call: String) async { calls.append(call); await withCheckedContinuation { held.append($0) } }
        func registerDevice(token: String, apnsEnvironment: String) async throws { await hold("PUT \(token)") }
        func unregisterDevice() async throws { await hold("DELETE") }
        func settings() async throws -> PushSettings { PushSettings(bookingRequests: true, cancellations: true) }
        func saveSettings(_ settings: PushSettings) async throws -> PushSettings { settings }
        func markRead(_ notificationID: UUID) async throws -> Int { 0 }
        func booking(_ id: UUID) async throws -> BackendEvent { throw CancellationError() }
        func reportDevice(_ info: DeviceInfo) async throws {}
    }

    /// Lets the tasks the test started run until `condition` holds.
    @MainActor
    private static func until(_ message: String, _ condition: () -> Bool) async {
        for _ in 0..<1_000 where !condition() { await Task.yield() }
        check(condition(), message)
    }

    @MainActor
    static func main() async throws {
        // Tap payloads (docs/push-notifications.md).
        let event = UUID(), notification = UUID()
        let cancelled = PushTap(userInfo: ["type": "booking_cancelled", "eventId": event.uuidString.lowercased(),
                                           "notificationId": notification.uuidString.lowercased(), "aps": ["badge": 2]])
        check(cancelled?.kind == .bookingCancelled && cancelled?.eventID == event && cancelled?.notificationID == notification
              && cancelled?.opensVisit == true, "A cancellation opens its visit")
        check(PushTap(userInfo: ["type": "request_cancelled", "eventId": event.uuidString])?.opensVisit == true, "A cancelled request opens its visit")
        check(PushTap(userInfo: ["type": "booking_request", "eventId": event.uuidString])?.opensVisit == false, "A new booking opens Home")
        check(PushTap(userInfo: ["type": "booking_confirmed", "eventId": event.uuidString])?.opensVisit == true, "A client's confirmation opens its visit")
        let older = try? JSONDecoder().decode(PushSettings.self, from: Data(#"{"bookingRequests":true,"cancellations":false}"#.utf8))
        check(older == PushSettings(bookingRequests: true, cancellations: false, confirmations: true), "Settings from a server without confirmations keep them on")
        check(PushTap(userInfo: ["type": "something_else"]) == nil && PushTap(userInfo: [:]) == nil, "Unknown pushes are ignored")

        // The banner: shown while the permission is off, ✕ hides it for a month, then it comes back.
        let suite = "PushCenterTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let state = AppDependencies()
        func center() -> PushCenter {
            PushCenter(repository: MockPushRepository(), session: state.session, router: state.router, bookings: state.bookingsStore,
                       preferences: state.notificationPreferences, defaults: defaults)
        }
        let push = center()
        check(!push.showsBanner(), "No banner while the permission is not known to be off")
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        push.dismissBanner(now: now)
        let month = Calendar.current.date(byAdding: .month, value: 1, to: now)!
        check(push.bannerHiddenUntil == month, "✕ hides the banner for one month")
        check(center().bannerHiddenUntil == month, "The snooze is kept on the phone across launches")

        // Without a signed-in session nothing is sent and a tap waits.
        await push.sessionReady()
        await push.didTap(cancelled!)
        check(push.openedVisit == nil, "A tap before sign-in opens nothing")
        push.sessionDidEnd()
        check(push.openedVisit == nil && push.bannerHiddenUntil == month, "Sign-out keeps the phone's banner snooze")

        // The toggles: read from and saved to the repository; sign-out turns both back on.
        let preferences = state.notificationPreferences
        check(!preferences.isLoaded && preferences.notifyBookingRequests && preferences.notifyCancellations, "Both toggles start on")
        let saved = await preferences.save(PushSettings(bookingRequests: false, cancellations: true))
        check(saved && preferences.isLoaded && !preferences.notifyBookingRequests && preferences.notifyCancellations, "A save applies the server's answer")
        let copy = AppDependencies()
        copy.notificationPreferences.adopt(from: preferences)
        check(!copy.notificationPreferences.notifyBookingRequests && copy.notificationPreferences.isLoaded, "The settings sheet's copy takes the values")
        state.session.logOut()
        check(!preferences.isLoaded && preferences.notifyBookingRequests && preferences.notifyCancellations, "Sign-out resets the toggles")

        // Device requests never overlap: a revoke while the token is being stored waits for it, then removes it;
        // permission back on while that removal runs stores the token again.
        let memory = MemorySession()
        memory.value = StoredSession(token: String(repeating: "a", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: UUID())
        let backend = BackendClient(baseURL: URL(string: "http://127.0.0.1:1/v1"), store: memory)
        try backend.restoreSession()
        let signedIn = AppDependencies(backend: backend)
        let devices = HeldDevices()
        var denied = false
        let device = PushCenter(repository: devices, session: signedIn.session, router: signedIn.router, bookings: signedIn.bookingsStore,
                                preferences: signedIn.notificationPreferences, defaults: defaults, permissionDenied: { denied })
        let token = Data([0xab, 0xcd])
        let first = Task { await device.didRegister(token: token) }
        await until("The token is sent") { devices.waiting == 1 }
        denied = true
        await device.syncDevice()
        check(devices.calls == ["PUT abcd"], "A revoke waits for the registration in flight")
        devices.release()
        await until("The late registration is removed") { devices.waiting == 1 }
        check(devices.calls == ["PUT abcd", "DELETE"], "The removal follows the registration")
        denied = false
        await device.syncDevice()
        devices.release()
        await until("The token is stored again") { devices.waiting == 1 }
        check(devices.calls == ["PUT abcd", "DELETE", "PUT abcd"], "Permission back on during the removal stores the token again")
        devices.release()
        await first.value
        check(devices.waiting == 0 && devices.calls.count == 3, "Nothing else is sent")
        print("PushCenterTests passed")
    }
}
