import Foundation

/// Which events push to the master's phones. Stored on the server, one row per master.
struct PushSettings: Codable, Equatable {
    var bookingRequests: Bool
    var cancellations: Bool
    /// The client confirmed a visit from the WhatsApp reminder.
    var confirmations: Bool = true
}

extension PushSettings {
    /// A server from before client confirmations sends no `confirmations`: on, as the server's default.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        bookingRequests = try values.decode(Bool.self, forKey: .bookingRequests)
        cancellations = try values.decode(Bool.self, forKey: .cancellations)
        confirmations = try values.decodeIfPresent(Bool.self, forKey: .confirmations) ?? true
    }
}

/// The phone this session runs on, kept on the server's session row.
struct DeviceInfo: Encodable, Equatable {
    var deviceModel: String
    var osVersion: String
    var appVersion: String
}

/// Push devices, push settings and the "read" mark of a tapped push, in feature terms.
/// See `docs/push-notifications.md` for the API.
@MainActor
protocol PushRepository: AnyObject {
    /// Registers this session's APNs token; `apnsEnvironment` is "sandbox" or "production".
    func registerDevice(token: String, apnsEnvironment: String) async throws
    /// Stops pushes to this session's phone.
    func unregisterDevice() async throws
    func settings() async throws -> PushSettings
    func saveSettings(_ settings: PushSettings) async throws -> PushSettings
    /// Marks one notification read and returns how many stay unread (the icon badge).
    func markRead(_ notificationID: UUID) async throws -> Int
    /// One visit in any status, for a push about a visit the app has not loaded.
    func booking(_ id: UUID) async throws -> BackendEvent
    func reportDevice(_ info: DeviceInfo) async throws
}

private struct DeviceRegistration: Encodable {
    var platform = "ios"
    var token: String
    var apnsEnvironment: String
    /// This app shows `booking_confirmed` pushes; older versions do not send it and never get them.
    var confirmations = true
}

private struct UnreadCount: Decodable { var unreadCount: Int }

final class BackendPushRepository: PushRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func registerDevice(token: String, apnsEnvironment: String) async throws {
        let _: EmptyResponse = try await backend.send("push-devices/current", method: "PUT",
            body: DeviceRegistration(token: token, apnsEnvironment: apnsEnvironment))
    }

    func unregisterDevice() async throws { try await backend.delete("push-devices/current") }

    /// A read through the coordinator: an answer from before a save or from another session is never applied.
    func settings() async throws -> PushSettings { try await requests.read("push-settings") }

    func saveSettings(_ settings: PushSettings) async throws -> PushSettings {
        try await backend.send("push-settings", method: "PUT", body: settings)
    }

    func markRead(_ notificationID: UUID) async throws -> Int {
        let result: UnreadCount = try await backend.send("notifications/\(notificationID.uuidString.lowercased())/read?confirmations=1",
            method: "PUT", body: [String: String]())
        return result.unreadCount
    }

    /// Through the coordinator too, so a visit of the master who signed out never reaches the next one.
    func booking(_ id: UUID) async throws -> BackendEvent { try await requests.read("bookings/\(id.uuidString.lowercased())") }

    func reportDevice(_ info: DeviceInfo) async throws {
        let _: EmptyResponse = try await backend.send("auth/session/device", method: "PUT", body: info)
    }
}

/// Previews and tests: nothing leaves the device.
final class MockPushRepository: PushRepository {
    private var stored = PushSettings(bookingRequests: true, cancellations: true)
    func registerDevice(token: String, apnsEnvironment: String) async throws {}
    func unregisterDevice() async throws {}
    func settings() async throws -> PushSettings { stored }
    func saveSettings(_ settings: PushSettings) async throws -> PushSettings { stored = settings; return settings }
    func markRead(_ notificationID: UUID) async throws -> Int { 0 }
    func booking(_ id: UUID) async throws -> BackendEvent { throw CancellationError() }
    func reportDevice(_ info: DeviceInfo) async throws {}
}
