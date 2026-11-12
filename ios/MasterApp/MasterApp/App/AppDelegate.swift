import UIKit
import UserNotifications

/// The system's push callbacks: the APNs token, a tapped push and a push that arrives while the app
/// is open. They are handed to the `PushCenter` of the running app; one that arrives before the
/// views built it (a cold start from a tap) waits here until `attach`.
@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    static private(set) weak var shared: AppDelegate?
    private weak var push: PushCenter?
    private var pendingToken: Data?
    private var pendingTap: PushTap?

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        Self.shared = self
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    /// The running app's push center; it gets whatever arrived before it existed.
    func attach(_ push: PushCenter) {
        self.push = push
        if let token = pendingToken { pendingToken = nil; Task { await push.didRegister(token: token) } }
        if let tap = pendingTap { pendingTap = nil; Task { await push.didTap(tap) } }
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        guard let push else { pendingToken = deviceToken; return }
        Task { await push.didRegister(token: deviceToken) }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // No token, no pushes: the simulator without a push environment, or no network. The next launch retries.
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound, .badge])
        Task { @MainActor in await self.push?.didReceiveInForeground() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let tap = PushTap(userInfo: response.notification.request.content.userInfo)
        completionHandler()
        guard let tap else { return }
        Task { @MainActor in
            guard let push = self.push else { self.pendingTap = tap; return }
            await push.didTap(tap)
        }
    }
}
