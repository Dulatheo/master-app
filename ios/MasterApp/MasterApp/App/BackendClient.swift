import Foundation
import Security
import CryptoKit

enum BackendError: LocalizedError {
    case configuration, connection, invalidResponse, keychain
    case server(Int, String)
    var errorDescription: String? {
        switch self {
        case .configuration: return L("backend.configuration")
        case .connection: return L("backend.connection")
        case .invalidResponse: return L("backend.invalidResponse")
        case .keychain: return L("backend.keychain")
        case .server(_, let message): return message
        }
    }
    var isUnauthorized: Bool { if case .server(401, _) = self { return true }; return false }
}

struct StoredSession: Codable {
    var token: String
    var expiresAt: Date
    var masterID: UUID
}

@MainActor
protocol SessionStore {
    func read() throws -> StoredSession?
    func write(_ session: StoredSession) throws
    func clear() throws
}

@MainActor
final class KeychainSessionStore: SessionStore {
    private static let servicePrefix = "me.jazu.app.session."
    private let service: String
    init(server: String) { service = Self.servicePrefix + server }
    private var query: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "master"] }
    /// Remove this app's sessions for every server, including old local/staging URLs.
    static func clearAllSessions() throws {
        let request: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else { throw BackendError.keychain }
        for item in items {
            guard let service = item[kSecAttrService as String] as? String,
                  service.hasPrefix(servicePrefix) else { continue }
            var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
            if let account = item[kSecAttrAccount as String] { query[kSecAttrAccount as String] = account }
            let deletion = SecItemDelete(query as CFDictionary)
            guard deletion == errSecSuccess || deletion == errSecItemNotFound else { throw BackendError.keychain }
        }
    }
    func read() throws -> StoredSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = value as? Data else { throw BackendError.keychain }
        return try JSONDecoder().decode(StoredSession.self, from: data)
    }
    func write(_ session: StoredSession) throws {
        let data = try JSONEncoder().encode(session)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw BackendError.keychain }
        } else if status != errSecSuccess { throw BackendError.keychain }
    }
    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw BackendError.keychain }
    }
}

enum BackendConfiguration {
    static var url: URL? {
        if let configured = ProcessInfo.processInfo.environment["MASTERAPP_API_URL"] ?? Bundle.main.object(forInfoDictionaryKey: "MasterAppAPIURL") as? String,
           !configured.isEmpty { return URL(string: configured) }
        return nil
    }
    /// The public site that serves `/book/<slug>` (Release: https://jazu.me). Without it the
    /// booking link uses the API host, as Debug does.
    static var bookingURL: URL? {
        guard let configured = Bundle.main.object(forInfoDictionaryKey: "MasterAppBookingURL") as? String,
              let url = URL(string: configured), url.scheme == "https", url.host != nil else { return nil }
        return url
    }
}

@MainActor
final class BackendClient {
    let baseURL: URL?
    private let session: URLSession
    private let store: SessionStore
    private let checksInstallation: Bool
    private(set) var credential: StoredSession?
    private var pendingKeys: [String: UUID] = [:]
    private let photoCache = NSCache<NSString, NSData>()
    init(baseURL: URL? = BackendConfiguration.url, session: URLSession? = nil, store: SessionStore? = nil) {
        self.baseURL = baseURL
        checksInstallation = store == nil
        photoCache.totalCostLimit = 12 * 1024 * 1024
        photoCache.countLimit = 14
        if let session { self.session = session } else {
            let configuration = URLSessionConfiguration.ephemeral
            configuration.timeoutIntervalForRequest = 15
            configuration.timeoutIntervalForResource = 25
            configuration.httpCookieStorage = nil
            self.session = URLSession(configuration: configuration)
        }
        self.store = store ?? KeychainSessionStore(server: baseURL?.absoluteString ?? "unconfigured")
    }
    func restoreSession() throws {
        if checksInstallation {
            try InstallationSessionReset.prepare(defaults: .standard) {
                try KeychainSessionStore.clearAllSessions()
                URLCache.shared.removeAllCachedResponses()
                HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
            }
        }
        // No local expiry check: the server moves a session's end forward on every request, so the stored
        // expiresAt is only the end as of sign-in. A session that really ended answers 401, which signs out.
        credential = try store.read()
    }
    func accept(_ verified: VerifiedSession) throws {
        let value = StoredSession(token: verified.token, expiresAt: verified.expiresAt, masterID: verified.master.id)
        try store.write(value)
        photoCache.removeAllObjects()
        credential = value
    }
    func clearSession() throws { try store.clear(); credential = nil; pendingKeys = [:]; photoCache.removeAllObjects() }

    func photoData(_ photo: ProfilePhoto) async throws -> Data {
        if let data = photo.data { return data }
        guard let masterID = credential?.masterID else { throw BackendError.server(401, L("backend.sessionExpired")) }
        let key = "\(masterID)/\(photo.id)" as NSString
        if let data = photoCache.object(forKey: key) { return data as Data }
        let data = try await requestData("photos/\(photo.id.uuidString)", method: "GET")
        guard credential?.masterID == masterID else { throw CancellationError() }
        photoCache.setObject(data as NSData, forKey: key, cost: data.count)
        return data
    }

    func get<T: Decodable>(_ path: String, authenticated: Bool = true, timeout: TimeInterval? = nil) async throws -> T { try await request(path, method: "GET", authenticated: authenticated, timeout: timeout) }
    func send<B: Encodable, T: Decodable>(_ path: String, method: String, body: B, authenticated: Bool = true) async throws -> T {
        try await request(path, method: method, data: encoder.encode(body), authenticated: authenticated)
    }
    func delete(_ path: String) async throws { let _: EmptyResponse = try await request(path, method: "DELETE") }
    // An ambiguous transport failure keeps the same key for an unchanged retry.
    // A confirmed response ends the attempt, allowing a later intentional booking.
    func create<B: Encodable, T: Decodable>(_ path: String, body: B) async throws -> T {
        let encoded = try encoder.encode(body)
        let fingerprint = "\(credential?.masterID.uuidString ?? "")/\(path)/" + SHA256.hash(data: encoded).map { String(format: "%02x", $0) }.joined()
        let key = pendingKeys[fingerprint] ?? UUID()
        pendingKeys[fingerprint] = key
        var object = try JSONSerialization.jsonObject(with: encoded) as! [String: Any]
        object["requestId"] = key.uuidString.lowercased()
        do {
            let result: T = try await request(path, method: "POST", data: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
            pendingKeys[fingerprint] = nil
            return result
        } catch {
            if case BackendError.server(let status, _) = error, (400..<500).contains(status) { pendingKeys[fingerprint] = nil }
            throw error
        }
    }
    private var encoder: JSONEncoder { let result = JSONEncoder(); result.outputFormatting = .sortedKeys; return result }
    private func request<T: Decodable>(_ path: String, method: String, data: Data? = nil, authenticated: Bool = true, timeout: TimeInterval? = nil) async throws -> T {
        let data = try await requestData(path, method: method, data: data, authenticated: authenticated, timeout: timeout)
        // Off the main actor: the workspace is large, and decoding it on launch blocked the UI.
        return try await Task.detached(priority: .userInitiated) { try Self.decode(T.self, from: data) }.value
    }
    nonisolated private static func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = BackendDate.parse(string) else { throw BackendError.invalidResponse }
            return date
        }
        do { return try decoder.decode(T.self, from: data) }
        catch { throw BackendError.invalidResponse }
    }
    private func requestData(_ path: String, method: String, data: Data? = nil, authenticated: Bool = true, timeout: TimeInterval? = nil) async throws -> Data {
        guard let baseURL, baseURL.scheme == "https" || loopbackTestURL(baseURL) else { throw BackendError.configuration }
        let parts = path.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        var url = URLComponents(url: baseURL.appendingPathComponent(String(parts[0])), resolvingAgainstBaseURL: false)!
        if parts.count > 1 { url.percentEncodedQuery = String(parts[1]) }
        guard let endpointURL = url.url else { throw BackendError.configuration }
        var request = URLRequest(url: endpointURL)
        if let timeout { request.timeoutInterval = timeout }
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = method; request.httpBody = data
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if authenticated {
            guard let credential else { throw BackendError.server(401, L("backend.sessionExpired")) }
            request.setValue("Bearer \(credential.token)", forHTTPHeaderField: "Authorization")
        }
        let result: (Data, URLResponse)
        #if DEBUG
        let trace = String(UUID().uuidString.prefix(8))
        let started = ProcessInfo.processInfo.systemUptime
        let endpoint = HTTPDebugLog.url(request.url)
        HTTPDebugLog.write("[\(trace)] --> \(method) \(endpoint)\n\(HTTPDebugLog.body(data))")
        #endif
        do { result = try await session.data(for: request) }
        catch {
            #if DEBUG
            let failure = error as NSError
            HTTPDebugLog.write("[\(trace)] !! \(method) \(endpoint) \(failure.domain) code=\(failure.code) (\(Int((ProcessInfo.processInfo.systemUptime - started) * 1000)) ms)")
            #endif
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw BackendError.connection
        }
        guard let response = result.1 as? HTTPURLResponse else { throw BackendError.invalidResponse }
        #if DEBUG
        HTTPDebugLog.write("[\(trace)] <-- \(response.statusCode) \(method) \(endpoint) (\(Int((ProcessInfo.processInfo.systemUptime - started) * 1000)) ms)\n\(HTTPDebugLog.body(result.0))")
        #endif
        guard (200..<300).contains(response.statusCode) else {
            let payload = (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any]
            // A known localization key shows the error in the master's language instead of the server's text.
            if let key = payload?["key"] as? String, L(key) != key { throw BackendError.server(response.statusCode, L(key)) }
            let message = payload?["message"] as? String ?? L("backend.requestFailed")
            throw BackendError.server(response.statusCode, message)
        }
        return result.0
    }
    /// Plain HTTP is accepted only for the loopback servers of the debug test
    /// harnesses; App Transport Security blocks it inside the app.
    private func loopbackTestURL(_ url: URL) -> Bool {
        #if DEBUG
        return url.scheme == "http" && ["127.0.0.1", "localhost"].contains(url.host?.lowercased() ?? "")
        #else
        return false
        #endif
    }
}
