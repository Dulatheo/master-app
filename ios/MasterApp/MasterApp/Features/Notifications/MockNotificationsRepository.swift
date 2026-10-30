import Foundation

/// For previews and the mock session: nothing waits, nothing is saved.
final class MockNotificationsRepository: NotificationsRepository {
    func pendingRequests() async throws -> [BackendEvent] { [] }

    func confirm(_ id: UUID) async throws {}

    func feed(filter: String, cursor: String?) async throws -> NotificationPage {
        NotificationPage(items: [], nextCursor: nil, unreadCount: 0, pendingCount: 0)
    }

    func decide(_ id: UUID, confirm: Bool) async throws {}
}
