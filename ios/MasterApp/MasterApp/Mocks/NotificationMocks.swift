import Foundation

/// Which filter chip a plain (non-request-card) notification row falls
/// under. `nil` on a `NotificationItem` means it only shows under "All".
enum NotificationFilter: CaseIterable, Hashable {
    case requests
    case cancellations

    var chipTitle: String {
        switch self {
        case .requests: return "Requests"
        case .cancellations: return "Cancellations"
        }
    }
}

enum NotificationTone {
    case brand
    case destructive
    case neutral
}

/// **Data residency:** `title`/`subtitle` here are free text and often
/// bake in a client's name directly (e.g. "Gulmira A. cancelled her
/// appointment"). A real backend needs to render that text server-side
/// from KZ-hosted client data rather than shipping raw client PII through
/// a third-party push/notification pipeline running in AWS.
struct NotificationItem: Identifiable {
    let id = UUID()
    let filter: NotificationFilter?
    let tone: NotificationTone
    let title: String
    let subtitle: String
    let timestamp: String
}

enum NotificationMocks {
    static let todayItems: [NotificationItem] = [
        NotificationItem(
            filter: .cancellations,
            tone: .destructive,
            title: "Gulmira A. cancelled her appointment",
            subtitle: "Aug 30 · 9 000 ₸",
            timestamp: "1h"
        ),
        NotificationItem(
            filter: nil,
            tone: .brand,
            title: "Aisulu T. confirmed her visit",
            subtitle: "Today, 10:00",
            timestamp: "3h"
        ),
    ]

    static let yesterdayItems: [NotificationItem] = [
        NotificationItem(
            filter: nil,
            tone: .neutral,
            title: "New client via your link",
            subtitle: "Zarina N. booked for Sep 2",
            timestamp: "yesterday"
        ),
        NotificationItem(
            filter: nil,
            tone: .neutral,
            title: "Subscription renewed",
            subtitle: "500 ₸ · next charge Oct 3",
            timestamp: "yesterday"
        ),
    ]
}
