import SwiftUI
import UIKit

/// The five root sections of the app, in tab-bar order.
enum AppTab: Int, CaseIterable, Identifiable {
    case home
    case schedule
    case clients
    case notifications
    case more

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .home: return Strings.TabBar.home
        case .schedule: return Strings.TabBar.schedule
        case .clients: return Strings.TabBar.clients
        case .notifications: return Strings.TabBar.notifications
        case .more: return Strings.TabBar.more
        }
    }

    var icon: String {
        switch self {
        case .home: return "house"
        case .schedule: return "calendar"
        case .clients: return "person.2"
        case .notifications: return "bell"
        case .more: return "ellipsis"
        }
    }

    /// The root `Screen` this tab shows. `AppState.screen` doubles as
    /// "which tab is selected" for the 5 root tabs -- there's no separate
    /// tab-selection state to keep in sync with it.
    var screen: Screen {
        switch self {
        case .home: return .home
        case .schedule: return .schedule
        case .clients: return .clients
        case .notifications: return .notifications
        case .more: return .more
        }
    }
}

/// Persistent bottom tab bar (5 items, rounded top corners) shown on
/// Home, Schedule, Clients, Notifications and More.
struct TabBarView: View {
    let selected: AppTab
    let onSelect: (AppTab) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(AppTab.allCases) { tab in
                Button {
                    onSelect(tab)
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.icon)
                            .font(.system(size: 20, weight: tab == selected ? .semibold : .regular))
                        Text(tab.title)
                            .font(.system(size: 10, weight: tab == selected ? .semibold : .medium))
                    }
                    .foregroundColor(tab == selected ? AppColor.brand : AppColor.textMuted)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(
            Color.white
                .clipShape(RoundedCorner(radius: 26, corners: [.topLeft, .topRight]))
                .ignoresSafeArea(edges: .bottom)
        )
    }
}

/// Rounds only the specified corners (top corners of the tab bar / sheets).
struct RoundedCorner: Shape {
    var radius: CGFloat
    var corners: UIRectCorner

    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(
            roundedRect: rect,
            byRoundingCorners: corners,
            cornerRadii: CGSize(width: radius, height: radius)
        )
        return Path(path.cgPath)
    }
}
