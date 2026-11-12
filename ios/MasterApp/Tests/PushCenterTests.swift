import Foundation

/// Host-side checks of the push pieces that need no system permission: the payload a tap carries,
/// the "notifications are off" banner's one-month snooze kept on the phone, and the server-backed
/// notification toggles over the mock repository.
@main
struct PushCenterTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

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
        print("PushCenterTests passed")
    }
}
