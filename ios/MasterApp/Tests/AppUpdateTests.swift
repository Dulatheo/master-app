import Foundation

/// Answers from `answers` in order; `nil` stands for a failed request.
@MainActor private final class FakeUpdateRepository: AppUpdateRepository {
    var answers: [AppUpdateResponse?]
    var calls = 0
    var versions: [String] = []
    init(_ answers: [AppUpdateResponse?]) { self.answers = answers }
    func configuration(version: String) async throws -> AppUpdateResponse {
        calls += 1; versions.append(version)
        guard let answer = answers.removeFirst() else { throw URLError(.notConnectedToInternet) }
        return answer
    }
}

@main struct AppUpdateTests {
    @MainActor static func main() async {
        let suite = "AppUpdateTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        func response(_ version: String, _ mode: String = "optional") -> AppUpdateResponse {
            AppUpdateResponse(update: AppUpdateOffer(mode: mode, targetVersion: version, storeUrl: URL(string: "https://apps.apple.com/app/id123")!, texts: [:]))
        }

        // Skips survive a restart but never hide a newer or a required version.
        let first = AppUpdateModel(backend: nil, defaults: defaults)
        first.apply(response("1.1.0")); precondition(first.offer != nil)
        first.skip(); precondition(first.offer == nil)
        let restarted = AppUpdateModel(backend: nil, defaults: defaults)
        restarted.apply(response("1.1.0")); precondition(restarted.offer == nil)
        restarted.apply(response("1.1.1")); precondition(restarted.offer != nil)
        restarted.apply(response("1.1.0", "required")); precondition(restarted.offer != nil)
        restarted.skip(); precondition(restarted.offer != nil)
        restarted.apply(AppUpdateResponse(update: nil)); precondition(restarted.offer == nil)

        // Versions go out as major.minor.patch, as on Android.
        precondition(AppUpdateModel.canonicalVersion("1.1") == "1.1.0")
        precondition(AppUpdateModel.canonicalVersion("1.2.3.4") == "1.2.3")
        precondition(AppUpdateModel.canonicalVersion("2") == "2.0.0")

        // An offline launch replays the cached answer; a failure does not start the 60 s pause.
        var now = Date(timeIntervalSince1970: 0)
        let online = FakeUpdateRepository([response("1.1.0", "required")])
        let launched = AppUpdateModel(repository: online, scope: "test", defaults: defaults, version: "1.0", now: { now })
        precondition(!launched.checked)
        await launched.check()
        precondition(launched.checked && launched.offer?.mode == "required")
        precondition(online.versions == ["1.0.0"])

        let offline = FakeUpdateRepository([nil, AppUpdateResponse(update: nil)])
        let next = AppUpdateModel(repository: offline, scope: "test", defaults: defaults, version: "1.0", now: { now })
        await next.check()
        precondition(next.checked && next.offer?.mode == "required")
        now += 1
        await next.check()
        precondition(offline.calls == 2 && next.offer == nil)
        now += 1
        await next.check()
        precondition(offline.calls == 2)

        // No cache and no answer: the gate opens.
        let fresh = AppUpdateModel(repository: FakeUpdateRepository([nil]), scope: "fresh", defaults: defaults, version: "1.0.0")
        await fresh.check()
        precondition(fresh.checked && fresh.offer == nil)
        print("PASS AppUpdateTests")
    }
}
