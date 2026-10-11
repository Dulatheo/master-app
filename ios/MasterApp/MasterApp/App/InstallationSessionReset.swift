import Foundation

/// The sandbox marker disappears on uninstall; Keychain credentials do not.
enum InstallationSessionReset {
    static let marker = "installation.sessionResetCompleted"

    static func prepare(defaults: UserDefaults, clear: () throws -> Void) throws {
        guard !defaults.bool(forKey: marker) else { return }
        // Migrate existing installs without signing users out on an app update.
        // A reinstallation has neither this marker nor the old onboarding setting.
        if defaults.object(forKey: "onboarding.introSeen") == nil {
            try clear()
        }
        // A failed cleanup must retry next launch and must never restore a stale token.
        defaults.set(true, forKey: marker)
    }
}
