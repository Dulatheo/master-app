import SwiftUI

/// Cancel button with confirmation, used in the Schedule timeline details.
struct CancelAppointmentButton: View {
    @EnvironmentObject private var appState: AppState
    let appointmentID: UUID
    let clientName: String
    var onCancelled: () -> Void = {}
    @State private var showsConfirmation = false

    var body: some View {
        Button(role: .destructive) {
            showsConfirmation = true
        } label: {
            Label(Strings.AppointmentCancellation.title, systemImage: "xmark.circle")
                .font(.subheadline.weight(.medium))
                .foregroundColor(.red)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .trailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(appState.bookingsStore.cancelledAppointmentIDs.contains(appointmentID))
        .modifier(
            AppointmentCancellationConfirmation(
                appointmentID: appointmentID, clientName: clientName,
                showsConfirmation: $showsConfirmation, onCancelled: onCancelled))
    }
}

private struct AppointmentCancellationConfirmation: ViewModifier {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var session: AuthSession
    let appointmentID: UUID
    let clientName: String
    @Binding var showsConfirmation: Bool
    var onCancelled: () -> Void = {}
    @State private var saveFailed = false

    func body(content: Content) -> some View {
        content
            .alert(Strings.AppointmentCancellation.title, isPresented: $showsConfirmation) {
                Button(Strings.AppointmentCancellation.keep, role: .cancel) {}
                Button(Strings.AppointmentCancellation.confirm, role: .destructive) {
                    Task {
                        if await appState.bookingsStore.cancelSavedAppointment(id: appointmentID) { onCancelled() }
                        else { saveFailed = true }
                    }
                }
            } message: {
                Text(Strings.AppointmentCancellation.message(name: clientName))
            }
            .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
                Button(Strings.Registration.done, role: .cancel) {}
            } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }
}
