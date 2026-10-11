import SwiftUI

/// Registration step 2 content: the service list clients will book from.
/// Adding and editing use a sheet presented from here -- it doesn't touch
/// `AppState.screen`, so returning from it lands back on this same step.
struct MyServicesStepView: View {
    var showAddButton = true
    var addRequest = 0
    @EnvironmentObject private var appState: AppState
    @State private var editorTarget: EditorTarget?
    @State private var pendingDelete: MockService?

    private enum EditorTarget: Identifiable {
        case add
        case edit(MockService)
        var id: String {
            switch self {
            case .add: return "add"
            case .edit(let service): return service.id.uuidString
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.myServicesSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                if appState.registrationDraft.services.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 8) {
                        ForEach(appState.registrationDraft.services) { service in
                            serviceRow(service)
                        }
                    }
                }

                if showAddButton {
                    SecondaryButton(title: Strings.Registration.addService) {
                        editorTarget = .add
                    }
                    .padding(.top, 14)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: addRequest) { _ in editorTarget = .add }
        .sheet(item: $editorTarget) { target in
            switch target {
            case .add: AddServiceView().appSheetStyle(showDragIndicator: false)
            case .edit(let service): AddServiceView(editing: service).appSheetStyle(showDragIndicator: false)
            }
        }
        .confirmationDialog(String(format: L("registration.deleteServiceQuestion"), pendingDelete?.name ?? ""),
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                            titleVisibility: .visible) {
            Button(L("registration.deleteService"), role: .destructive) {
                if let service = pendingDelete { appState.registrationDraft.services.removeAll { $0.id == service.id } }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: {
            Text(L("registration.deleteServiceHint"))
        }
    }

    private func serviceRow(_ service: MockService) -> some View {
        Card(radius: Radius.cardSmall, padding: 14) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(service.name)
                        .font(AppFont.rowTitle)
                        .foregroundColor(AppColor.ink)
                    Text(service.duration)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }
                Spacer()
                Text(service.price)
                    .font(AppFont.rowTitle)
                    .foregroundColor(AppColor.ink)
                Menu {
                    Button { editorTarget = .edit(service) } label: { Label(L("registration.editService"), systemImage: "pencil") }
                    Button(role: .destructive) { pendingDelete = service } label: { Label(L("registration.deleteService"), systemImage: "trash") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(L("registration.editService"))
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { editorTarget = .edit(service) }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Text(Strings.Registration.noServicesTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
            Text(Strings.Registration.noServicesSubtitle)
                .font(.system(size: 12.5))
                .foregroundColor(AppColor.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .foregroundColor(AppColor.dashedBorder)
        )
    }
}

#Preview {
    MyServicesStepView().environmentObject(AppState())
}
