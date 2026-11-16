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
    private var lastCheck: Date?
    init(backend: BackendClient?, defaults: UserDefaults = .standard) { self.repository = backend.map { BackendAppUpdateRepository(backend: $0) }; self.defaults = defaults; self.scope = "appUpdate:" + (backend?.baseURL?.absoluteString ?? "preview"); checked = backend == nil }
    func check() async {
        guard !loading, let repository else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < 60 { return }
        loading = true
        defer { loading = false; checked = true; lastCheck = Date() }
        let version = AppInfo.version.split(separator: ".").map(String.init)
        let normalized = (version + Array(repeating: "0", count: max(0, 3 - version.count))).joined(separator: ".")
        let key = scope + ":cache:" + normalized
        do {
            let response: AppUpdateResponse = try await repository.configuration(version: normalized)
            defaults.set(try JSONEncoder().encode(response), forKey: key)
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
