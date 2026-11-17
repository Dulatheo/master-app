import SwiftUI

/// Hosts five stable sections in the native tab bar. `AppRouter.screen` is
/// both "which top-level screen is showing" and
/// "which tab is selected" for the 5 root tabs -- see `AppTab.screen`.
/// "New appointment" is a `.sheet` attached once here, the common ancestor
/// of every tab that can open it, rather than a separate top-level
/// `Screen` -- so opening it animates as a native modal instead of an
/// instant screen swap. Client Detail lives inside `ClientsListView`'s own
/// `NavigationStack` push, so the tab bar stays visible there, matching
/// standard iOS tab+stack navigation.
struct MainTabShell: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var clients: ClientsStore
    @EnvironmentObject private var bookings: BookingsStore
    @EnvironmentObject private var bookingRequests: BookingRequestsStore
    @EnvironmentObject private var bookingSettings: BookingSettingsStore
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var schedule: ScheduleStore
    @EnvironmentObject private var newAppointment: NewAppointmentStore
    @EnvironmentObject private var push: PushCenter
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var subscription: SubscriptionStore

    var body: some View {
        TabBarView(selection: tabSelection) { tab in
            switch tab {
            case .home:
                HomeView()
            case .schedule:
                ScheduleView()
            case .clients:
                ClientsListView(store: clients, bookings: bookings)
            case .notifications:
                NotificationsView(store: bookingRequests, settings: bookingSettings,
                                  refreshWorkspace: { await session.refreshWorkspace() })
            case .more:
                MoreView()
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .preferredColorScheme(.light)
        // The plan decides which features open the paywall, on every tab.
        .task { await subscription.load() }
        // Over the tab bar too: the timeline's quick-create sheet and its dim.
        .overlay { TimelineCreateOverlay() }
        .sheet(isPresented: $newAppointment.isPresented, onDismiss: {
            if let notice = newAppointment.takeNotice() {
                SuccessBanner.show(notice.text, action: notice.reveal.map { id in
                    { schedule.revealCreatedAppointment(id) }
                })
            }
        }) {
            NewAppointmentView(client: newAppointment.client, date: newAppointment.date, start: newAppointment.start, services: newAppointment.services)
                // Over the booking form, since a second sheet cannot come from the tabs while it is up.
                .sheet(item: pushVisit(active: true)) { visit in
                    AppointmentDetailSheet(bookingID: visit.id).appEnvironment(dependencies)
                }
        }
        // A tapped push about a cancellation opens that visit over whichever tab is showing.
        .sheet(item: pushVisit(active: !newAppointment.isPresented)) { visit in
            AppointmentDetailSheet(bookingID: visit.id).appEnvironment(dependencies)
        }
        // The master has seen the notifications: the icon badge goes.
        .onChange(of: router.screen) { screen in
            if screen == .notifications { push.inboxOpened() }
        }
    }

    /// The push-opened visit, offered to one presenter at a time: the booking form while it is up, else the tabs.
    private func pushVisit(active: Bool) -> Binding<PushVisit?> {
        Binding(get: { active ? push.openedVisit : nil }, set: { push.openedVisit = $0 })
    }

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { AppTab.allCases.first { $0.screen == router.screen } ?? .home },
            set: { tab in
                if tab == .schedule && router.screen != .schedule {
                    schedule.scheduleDate = Date()
                }
                router.go(to: tab.screen)
            }
        )
    }
}

#Preview {
    MainTabShell().appEnvironment(AppDependencies())
}
