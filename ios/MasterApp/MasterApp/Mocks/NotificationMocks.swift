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
            title: "Гульмира А. отменила запись",
            subtitle: "30 авг · 9 000 ₸",
            timestamp: "1 ч"
        ),
        NotificationItem(
            filter: nil,
            tone: .brand,
            title: "Айсулу Т. подтвердила визит",
            subtitle: "Сегодня, 10:00",
            timestamp: "3 ч"
        ),
    ]

    static let yesterdayItems: [NotificationItem] = [
        NotificationItem(
            filter: nil,
            tone: .neutral,
            title: "Новый клиент по вашей ссылке",
            subtitle: "Зарина Н. записалась на 2 сен",
            timestamp: "вчера"
        ),
        NotificationItem(
            filter: nil,
            tone: .neutral,
            title: "Подписка продлена",
            subtitle: "500 ₸ · следующее списание 3 окт",
            timestamp: "вчера"
        ),
    ]
}
