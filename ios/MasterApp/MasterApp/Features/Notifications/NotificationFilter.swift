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
