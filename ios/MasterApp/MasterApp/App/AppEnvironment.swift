import SwiftUI

extension View {
    /// The shared objects screens read from the environment. Sheets get them
    /// explicitly as well, the same way they already get `AppState`.
    func appEnvironment(_ state: AppState) -> some View {
        environmentObject(state).environmentObject(state.clientsStore).environmentObject(state.bookingsStore)
            .environmentObject(state.scheduleStore).environmentObject(state.newAppointmentStore)
            .environmentObject(state.scheduleViewModel).environmentObject(state.newAppointmentViewModel)
    }
}
