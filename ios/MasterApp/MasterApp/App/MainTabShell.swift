import SwiftUI

/// Hosts the current root tab's content above the persistent bottom tab
/// bar. `AppState.screen` is both "which top-level screen is showing" and
/// "which tab is selected" for the 5 root tabs -- see `AppTab.screen`.
/// Not shown for Client Detail or New Appointment, which are pushed on
/// top without tab-bar chrome, matching the prototype.
struct MainTabShell: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch appState.screen {
                case .home:
                    HomeView()
                case .schedule:
                    ScheduleView()
                case .clients:
                    ClientsListView()
                case .notifications:
                    NotificationsView()
                case .more:
                    MoreView()
                default:
                    // Unreachable: RootView only ever shows MainTabShell
                    // for these 5 cases. Still required for exhaustiveness
                    // since this switch covers the full `Screen` type.
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            TabBarView(selected: currentTab) { tab in
                appState.go(to: tab.screen)
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
    }

    private var currentTab: AppTab {
        AppTab.allCases.first { $0.screen == appState.screen } ?? .home
    }
}

#Preview {
    MainTabShell().environmentObject(AppState())
}
