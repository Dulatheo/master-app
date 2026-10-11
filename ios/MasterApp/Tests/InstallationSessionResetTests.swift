import Foundation

@main
struct InstallationSessionResetTests {
    static func main() throws {
        let suite = "InstallationSessionResetTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var cleanups = 0
        try InstallationSessionReset.prepare(defaults: defaults) { cleanups += 1 }
        precondition(cleanups == 1)
        try InstallationSessionReset.prepare(defaults: defaults) { cleanups += 1 }
        precondition(cleanups == 1, "Normal launch/update must preserve the session")
        defaults.removePersistentDomain(forName: suite)
        try InstallationSessionReset.prepare(defaults: defaults) { cleanups += 1 }
        precondition(cleanups == 2, "Reinstall must clear the old Keychain session")
        defaults.removePersistentDomain(forName: suite)
        defaults.set(true, forKey: "onboarding.introSeen")
        try InstallationSessionReset.prepare(defaults: defaults) { cleanups += 1 }
        precondition(cleanups == 2, "Existing installations migrate without logout")
        defaults.removePersistentDomain(forName: suite)
        enum Failure: Error { case cleanup }
        do {
            try InstallationSessionReset.prepare(defaults: defaults) { throw Failure.cleanup }
            preconditionFailure("Cleanup failure must block restoration")
        } catch Failure.cleanup {}
        precondition(!defaults.bool(forKey: InstallationSessionReset.marker))
        try InstallationSessionReset.prepare(defaults: defaults) { cleanups += 1 }
        precondition(cleanups == 3, "Failed cleanup must retry")
        print("Installation session reset tests passed")
    }
}
