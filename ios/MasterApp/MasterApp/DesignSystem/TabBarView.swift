import SwiftUI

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

/// Native tabs adopt Liquid Glass on iOS 26 and the system appearance on
/// earlier versions. Keep stable tab identities so each navigation stack
/// and scroll position survives switching sections.
struct TabBarView<Content: View>: View {
    @Binding var selection: AppTab
    @ViewBuilder var content: (AppTab) -> Content

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases) { tab in
                content(tab)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(AppColor.screenBackground.ignoresSafeArea())
                    .tabItem {
                        Label(tab.title, systemImage: tab.icon)
                    }
                    .tag(tab)
            }
        }
        .tint(AppColor.brand)
    }
}
