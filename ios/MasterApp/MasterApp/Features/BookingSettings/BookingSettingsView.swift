import SwiftUI

/// Publication is explicit: a saved private profile does not publish a page.
/// [state] is the AppState that runs the saves, not the one in the environment: the settings
/// sheet puts its editor copy there. It supplies `isBusy` and `lastError` only.
/// TODO(arch): both move to the request coordinator's own state (module 8).
struct BookingSettingsView: View {
    @ObservedObject var viewModel: BookingSettingsViewModel
    @ObservedObject var state: AppState
    @State private var saveFailed = false

    private var onlineHint: String { L("bookingPage.publicInfo") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            setting(
                L("bookingPage.enabled"),
                hint: onlineHint,
                isOn: Binding(
                    get: { viewModel.enabled },
                    set: { enabled in Task { saveFailed = !(await viewModel.setEnabled(enabled)) } }
                )
            )
            setting(
                L("bookingPage.autoConfirm"),
                hint: L("bookingPage.approvalHint"),
                isOn: Binding(
                    get: { viewModel.autoConfirm },
                    set: { enabled in Task { saveFailed = !(await viewModel.setAutoConfirm(enabled)) } }
                )
            )
            setting(
                L("bookingPage.clientsOnly"),
                hint: L("bookingPage.clientsOnlyHint"),
                isOn: Binding(
                    get: { viewModel.clientsOnly },
                    set: { enabled in Task { saveFailed = !(await viewModel.setClientsOnly(enabled)) } }
                )
            )
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(state.lastError ?? L("backend.requestFailed")) }
    }

    private func setting(_ title: String, hint: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: isOn)
                .disabled(state.isBusy || !viewModel.canEdit)
            Text(hint)
                .font(AppFont.bodySmall)
                .foregroundColor(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
