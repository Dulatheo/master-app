import SwiftUI

@main
struct MasterAppApp: App {
    /// The push callbacks (token, taps) only come through an app delegate.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
