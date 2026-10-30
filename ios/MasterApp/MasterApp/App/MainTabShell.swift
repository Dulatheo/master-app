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
                ClientsListView(store: appState.clientsStore, bookings: appState.bookingsStore)
            case .notifications:
                NotificationsView(store: appState.bookingRequestsStore, settings: appState.bookingSettingsStore,
                                  refreshWorkspace: { await appState.refreshWorkspace() })
            case .more:
                MoreView()
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .preferredColorScheme(.light)
        // Over the tab bar too: the timeline's quick-create sheet and its dim.
        .overlay { TimelineCreateOverlay() }
        .sheet(isPresented: $appState.isNewAppointmentPresented, onDismiss: {
            let id = appState.createdAppointmentToReveal
            appState.createdAppointmentToReveal = nil
            if let notice = appState.appointmentNotice {
                appState.appointmentNotice = nil
                SuccessBanner.show(notice, action: id.map { id in
                    { appState.revealCreatedAppointment(id) }
                })
            }
        }) {
            NewAppointmentView(client: appState.newAppointmentClient, date: appState.newAppointmentDate, start: appState.newAppointmentStart, services: appState.newAppointmentServices)
        }
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { AppTab.allCases.first { $0.screen == appState.screen } ?? .home },
            set: { tab in
                if tab == .schedule && appState.screen != .schedule {
                    appState.scheduleDate = Date()
                }
                appState.go(to: tab.screen)
            }
        )
    }
}

#Preview {
    MainTabShell().appEnvironment(AppState())
}
