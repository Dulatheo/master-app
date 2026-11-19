import Foundation

/// Booking requests and the notifications feed in feature terms.
/// The requests read and the Home confirm go through `RequestCoordinator`; the feed and its
/// decisions are sent straight to the backend, as the Notifications screen always did.
@MainActor
protocol NotificationsRepository: AnyObject {
    /// The waiting booking requests.
    func pendingRequests() async throws -> [BackendEvent]
    /// Confirms one request. Callers wrap it in `RequestCoordinator.write`.
    func confirm(_ id: UUID) async throws
    /// One page of the feed; [filter] is "all", "requests" or "cancellations", [cursor] the previous page's `nextCursor`.
    /// The feed includes `booking_confirmed` (the client confirmed from the WhatsApp reminder).
    func feed(filter: String, cursor: String?) async throws -> NotificationPage
    /// Confirms or declines a request from the feed, with no busy lock.
    func decide(_ id: UUID, confirm: Bool) async throws
}

final class BackendNotificationsRepository: NotificationsRepository {
    static let requestsPath = "booking-requests"

    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func pendingRequests() async throws -> [BackendEvent] {
        let page: BookingRequestPage = try await requests.read(Self.requestsPath)
        return page.items
    }

    func confirm(_ id: UUID) async throws {
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/confirm", method: "PUT", body: [String: String]())
    }

    func feed(filter: String, cursor: String?) async throws -> NotificationPage {
        let path = "notifications?filter=\(filter)&limit=20&confirmations=1"
        guard let cursor else { return try await backend.get(path) }
        let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cursor
        return try await backend.get("\(path)&cursor=\(encoded)")
    }

    func decide(_ id: UUID, confirm: Bool) async throws {
        let action = confirm ? "confirm" : "cancel"
        let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/\(action)", method: "PUT", body: [String: String]())
    }
}
