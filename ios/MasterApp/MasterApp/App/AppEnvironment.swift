import SwiftUI

extension View {
    /// The shared objects screens read from the environment. Sheets get them
    /// explicitly as well, because a sheet rebuilt by a legacy view must not lose them.
    func appEnvironment(_ dependencies: AppDependencies) -> some View {
        environmentObject(dependencies).environmentObject(dependencies.session)
            .environmentObject(dependencies.router).environmentObject(dependencies.registration)
            .environmentObject(dependencies.profile).environmentObject(dependencies.notificationPreferences)
            .environmentObject(dependencies.push).environmentObject(dependencies.updates)
            .environmentObject(dependencies.clientsStore).environmentObject(dependencies.promotionsStore)
            .environmentObject(dependencies.bookingsStore).environmentObject(dependencies.breaksStore)
            .environmentObject(dependencies.scheduleStore).environmentObject(dependencies.newAppointmentStore)
            .environmentObject(dependencies.bookingSettingsStore).environmentObject(dependencies.historyStore)
            .environmentObject(dependencies.bookingRequestsStore).environmentObject(dependencies.subscriptionStore)
            .environmentObject(dependencies.scheduleViewModel).environmentObject(dependencies.newAppointmentViewModel)
    }
}
