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
    @State private var showAppointmentNotice = false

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
        .sheet(isPresented: $appState.isNewAppointmentPresented, onDismiss: {
            showAppointmentNotice = appState.appointmentNotice != nil
        }) {
            NewAppointmentView(client: appState.newAppointmentClient, date: appState.newAppointmentDate, start: appState.newAppointmentStart)
        }
        .alert(appState.appointmentNotice ?? Strings.NewAppointment.appointmentsCreated(1), isPresented: $showAppointmentNotice) {
            Button(Strings.NewAppointment.viewInSchedule) {
                appState.appointmentNotice = nil
                appState.go(to: .schedule)
            }
            Button(Strings.Registration.done, role: .cancel) { appState.appointmentNotice = nil }
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { AppTab.allCases.first { $0.screen == appState.screen } ?? .home },
            set: { appState.go(to: $0.screen) }
        )
    }
}

#Preview {
    MainTabShell().environmentObject(AppState())
}
