import SwiftUI

extension View {
    /// The shared objects screens read from the environment. Sheets get them
    /// explicitly as well, the same way they already get `AppState`.
    func appEnvironment(_ state: AppState) -> some View {
        let dependencies = state.dependencies
        return environmentObject(state).environmentObject(dependencies.session)
            .environmentObject(dependencies.clientsStore).environmentObject(dependencies.bookingsStore)
            .environmentObject(dependencies.scheduleStore).environmentObject(dependencies.newAppointmentStore)
            .environmentObject(dependencies.scheduleViewModel).environmentObject(dependencies.newAppointmentViewModel)
    }
}
