import SwiftUI

/// Hosts five stable sections in the native tab bar. `AppState.screen` is
/// both "which top-level screen is showing" and
/// "which tab is selected" for the 5 root tabs -- see `AppTab.screen`.
/// "New appointment" is a `.sheet` attached once here, the common ancestor
/// of every tab that can open it, rather than a separate top-level
/// `Screen` -- so opening it animates as a native modal instead of an
/// instant screen swap. Client Detail lives inside `ClientsListView`'s own
/// `NavigationStack` push, so the tab bar stays visible there, matching
/// standard iOS tab+stack navigation.
struct MainTabShell: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        TabBarView(selection: tabSelection) { tab in
            switch tab {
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
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .preferredColorScheme(.light)
        // Over the tab bar too: the timeline's quick-create sheet and its dim.
        .overlay { TimelineCreateOverlay() }
        .sheet(isPresented: $appState.isNewAppointmentPresented, onDismiss: {
            if let id = appState.createdAppointmentToReveal {
                appState.createdAppointmentToReveal = nil
                appState.go(to: .schedule)
                appState.timelineHighlight = id
                DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                    if appState.timelineHighlight == id { appState.timelineHighlight = nil }
                }
            }
            // Confirm once the form is gone, so the banner lands on the schedule.
            if let notice = appState.appointmentNotice {
                appState.appointmentNotice = nil
                SuccessBanner.show(notice)
            }
        }) {
            NewAppointmentView(client: appState.newAppointmentClient, date: appState.newAppointmentDate, start: appState.newAppointmentStart)
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { AppTab.allCases.first { $0.screen == appState.screen } ?? .home },
            set: { tab in
                if tab == .schedule && appState.screen != .schedule,
                   UserDefaults.standard.string(forKey: "schedule.displayMode") == "calendar" {
                    appState.scheduleDate = Date()
                }
                appState.go(to: tab.screen)
            }
        )
    }
}

#Preview {
    MainTabShell().environmentObject(AppState())
}
