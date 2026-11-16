import Foundation
import Combine

struct AppUpdateResponse: Codable {
    let update: AppUpdateOffer?
}
struct AppUpdateOffer: Codable {
    let mode: String
    let targetVersion: String
    let storeUrl: URL
    let texts: [String: Copy]
    struct Copy: Codable { let title: String; let message: String; let update: String; let skip: String }
}

@MainActor protocol AppUpdateRepository {
    func configuration(version: String) async throws -> AppUpdateResponse
}
@MainActor final class BackendAppUpdateRepository: AppUpdateRepository {
    private let backend: BackendClient
    init(backend: BackendClient) { self.backend = backend }
    func configuration(version: String) async throws -> AppUpdateResponse {
        try await backend.get("app-config?platform=ios&version=\(version)", authenticated: false, timeout: 5)
    }
}

/// Installation-wide startup gate, independent of account state.
@MainActor final class AppUpdateModel: ObservableObject {
    @Published private(set) var checked = false
    @Published private(set) var offer: AppUpdateOffer?
    private let repository: AppUpdateRepository?
    private let defaults: UserDefaults
    private let scope: String
    private var loading = false
    private let version: String
    private let now: () -> Date
    /// The last answer from the server; a failed request leaves it alone, so the next activation asks again.
    private var lastCheck: Date?

    convenience init(backend: BackendClient?, defaults: UserDefaults = .standard) {
        self.init(repository: backend.map { BackendAppUpdateRepository(backend: $0) },
                  scope: "appUpdate:" + (backend?.baseURL?.absoluteString ?? "preview"), defaults: defaults)
    }
    init(repository: AppUpdateRepository?, scope: String, defaults: UserDefaults = .standard,
         version: String = AppInfo.version, now: @escaping () -> Date = Date.init) {
        self.repository = repository; self.defaults = defaults; self.scope = scope
        self.version = Self.canonicalVersion(version); self.now = now
        checked = repository == nil
    }

    /// The installed version as the server compares it: `major.minor.patch`. Missing parts are `0` ("1.1" → "1.1.0")
    /// and parts after the third are ignored. Android does the same.
    static func canonicalVersion(_ raw: String) -> String {
        let parts = raw.split(separator: ".").prefix(3).map(String.init)
        return (parts + Array(repeating: "0", count: 3 - parts.count)).joined(separator: ".")
    }

    func check() async {
        guard !loading, let repository else { return }
        if let lastCheck, now().timeIntervalSince(lastCheck) < 60 { return }
        loading = true
        defer { loading = false; checked = true }
        let key = scope + ":cache:" + version
        do {
            let response: AppUpdateResponse = try await repository.configuration(version: version)
            defaults.set(try JSONEncoder().encode(response), forKey: key)
            lastCheck = now()
            apply(response)
        } catch {
            if let data = defaults.data(forKey: key), let response = try? JSONDecoder().decode(AppUpdateResponse.self, from: data) { apply(response) }
        }
    }
    func apply(_ response: AppUpdateResponse) {
        guard let value = response.update, ["required", "optional"].contains(value.mode),
              value.storeUrl.scheme == "https", value.storeUrl.host == "apps.apple.com" else { offer = nil; return }
        let skipped = defaults.stringArray(forKey: scope + ":skipped") ?? []
        offer = value.mode == "optional" && skipped.contains(value.targetVersion) ? nil : value
    }
    func skip() {
        guard let offer, offer.mode == "optional" else { return }
        var skipped = defaults.stringArray(forKey: scope + ":skipped") ?? []
        if !skipped.contains(offer.targetVersion) { skipped.append(offer.targetVersion) }
        defaults.set(skipped, forKey: scope + ":skipped")
        self.offer = nil
    }
}
