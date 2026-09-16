import SwiftUI

/// Shared confirmation flow for Home, the Schedule list and timeline details.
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
        .disabled(appState.cancelledAppointmentIDs.contains(appointmentID))
        .modifier(
            AppointmentCancellationConfirmation(
                appointmentID: appointmentID, clientName: clientName,
                showsConfirmation: $showsConfirmation, onCancelled: onCancelled))
    }
}

/// A regular tap opens a menu beside the card; note-expansion buttons remain
/// independent controls. Used only for appointment rows, never break rows.
struct AppointmentRowMenu: ViewModifier {
    let appointmentID: UUID
    let clientName: String
    var isEnabled = true
    @State private var showsMenu = false
    @State private var showsConfirmation = false
    @State private var requestsConfirmation = false
    @State private var tapPoint: CGPoint?

    func body(content: Content) -> some View {
        if isEnabled {
            content
                .contentShape(Rectangle())
                .onTapGesture(coordinateSpace: .local) { point in
                    guard isEnabled else { return }
                    tapPoint = point
                    showsMenu = true
                }
                .accessibilityAction(named: Text(Strings.AppointmentCancellation.title)) {
                    guard isEnabled else { return }
                    tapPoint = nil
                    showsMenu = true
                }
                .popover(isPresented: $showsMenu, attachmentAnchor: anchor, arrowEdge: .top) {
                    Button(role: .destructive) {
                        requestsConfirmation = true
                        showsMenu = false
                    } label: {
                        Label(Strings.AppointmentCancellation.action, systemImage: "xmark.circle")
                            .foregroundColor(.red)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .frame(width: 240)
                    .fixedSize(horizontal: false, vertical: true)
                    .preferredColorScheme(.light)
                    .presentationCompactAdaptation(.popover)
                    .onDisappear {
                        guard requestsConfirmation else { return }
                        requestsConfirmation = false
                        showsConfirmation = true
                    }
                }
                .modifier(
                    AppointmentCancellationConfirmation(
                        appointmentID: appointmentID, clientName: clientName,
                        showsConfirmation: $showsConfirmation))
        } else {
            content
        }
    }

    private var anchor: PopoverAttachmentAnchor {
        if let tapPoint { return .rect(.rect(CGRect(origin: tapPoint, size: CGSize(width: 1, height: 1)))) }
        return .rect(.bounds)
    }
}

private struct AppointmentCancellationConfirmation: ViewModifier {
    @EnvironmentObject private var appState: AppState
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
                        if await appState.cancelSavedAppointment(id: appointmentID) { onCancelled() }
                        else { saveFailed = true }
                    }
                }
            } message: {
                Text(Strings.AppointmentCancellation.message(name: clientName))
            }
            .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
                Button(Strings.Registration.done, role: .cancel) {}
            } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }
}
