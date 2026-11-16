import Foundation

@main struct AppUpdateTests {
    @MainActor static func main() {
        let suite = "AppUpdateTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func response(_ version: String, _ mode: String = "optional") -> AppUpdateResponse {
            AppUpdateResponse(update: AppUpdateOffer(mode: mode, targetVersion: version, storeUrl: URL(string: "https://apps.apple.com/app/id123")!, texts: [:]))
        }
        let first = AppUpdateModel(backend: nil, defaults: defaults)
        first.apply(response("1.1.0")); precondition(first.offer != nil)
        first.skip(); precondition(first.offer == nil)
        let restarted = AppUpdateModel(backend: nil, defaults: defaults)
        restarted.apply(response("1.1.0")); precondition(restarted.offer == nil)
        restarted.apply(response("1.1.1")); precondition(restarted.offer != nil)
        restarted.apply(response("1.1.0", "required")); precondition(restarted.offer != nil)
        restarted.skip(); precondition(restarted.offer != nil)
        restarted.apply(AppUpdateResponse(update: nil)); precondition(restarted.offer == nil)
        print("PASS AppUpdateTests")
    }
}
