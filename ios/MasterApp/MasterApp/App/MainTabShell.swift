import SwiftUI

/// Hosts the current root tab's content above the persistent bottom tab
/// bar. `AppState.screen` is both "which top-level screen is showing" and
/// "which tab is selected" for the 5 root tabs -- see `AppTab.screen`.
/// "New appointment" is a `.sheet` attached once here, the common ancestor
/// of every tab that can open it, rather than a separate top-level
/// `Screen` -- so opening it animates as a native modal instead of an
/// instant screen swap. Client Detail lives inside `ClientsListView`'s own
/// `NavigationStack` push, so the tab bar stays visible there, matching
/// standard iOS tab+stack navigation.
struct MainTabShell: View {
    @EnvironmentObject private var appState: AppState
    @State private var showAppointmentNotice = false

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
                case .auth, .registration:
                    // Unreachable: RootView only ever shows MainTabShell
                    // for the 5 tab cases above. Still required for
                    // exhaustiveness since this switch covers the full
                    // `Screen` type.
                    EmptyView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            TabBarView(selected: currentTab) { tab in
                appState.go(to: tab.screen)
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(isPresented: $appState.isNewAppointmentPresented, onDismiss: {
            showAppointmentNotice = appState.appointmentNotice != nil
        }) {
            NewAppointmentView(client: appState.newAppointmentClient, date: appState.newAppointmentDate)
        }
        .alert(appState.appointmentNotice ?? "Appointment created", isPresented: $showAppointmentNotice) {
            Button("View in Schedule") {
                appState.appointmentNotice = nil
                appState.go(to: .schedule)
            }
            Button("Done", role: .cancel) { appState.appointmentNotice = nil }
        }
    }

    private var currentTab: AppTab {
        AppTab.allCases.first { $0.screen == appState.screen } ?? .home
    }
}

#Preview {
    MainTabShell().environmentObject(AppState())
}
