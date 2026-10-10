#if DEBUG
import Foundation

enum HTTPDebugLog {
    private static let hidden: Set<String> = ["code", "otp", "password", "secret", "authorization", "cookie", "setcookie", "apikey", "phone", "clientphone", "email", "data"]
    private static func redact(_ value: Any) -> Any {
        if let object = value as? [String: Any] {
            return object.reduce(into: [String: Any]()) { result, pair in
                let key = pair.key.lowercased().filter { $0.isLetter || $0.isNumber }
                result[pair.key] = hidden.contains(key) || key.contains("token") || key.contains("secret") || key.contains("password")
                    ? "[hidden]" : redact(pair.value)
            }
        }
        if let array = value as? [Any] { return array.map(redact) }
        return value
    }
    static func body(_ data: Data?) -> String {
        guard let data, !data.isEmpty else { return "<empty>" }
        guard data.count <= 1_048_576 else { return "<body omitted: \(data.count) bytes>" }
        guard let value = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]),
              let safe = try? JSONSerialization.data(withJSONObject: redact(value), options: [.prettyPrinted, .sortedKeys, .fragmentsAllowed]),
              let text = String(data: safe, encoding: .utf8) else { return "<non-JSON body: \(data.count) bytes>" }
        return text.count > 16_000 ? String(text.prefix(16_000)) + "\n<truncated>" : text
    }
    static func url(_ url: URL?) -> String {
        guard let url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return "<invalid URL>" }
        parts.user = nil; parts.password = nil; parts.fragment = nil
        parts.queryItems = parts.queryItems?.map { ["day", "minutes", "services"].contains($0.name) ? $0 : URLQueryItem(name: $0.name, value: "[hidden]") }
        return parts.string ?? "<invalid URL>"
    }
    static func write(_ message: String) { print("[MasterAppAPI] \(message)") }
}
#endif
