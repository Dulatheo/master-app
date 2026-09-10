import SwiftUI

/// Registration step 4 content: the service list clients will book from.
/// "Add service" is a sheet presented from here -- it doesn't touch
/// `AppState.screen`, so returning from it lands back on this same step.
struct MyServicesStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showAddService = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.myServicesTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)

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

                Button(Strings.Registration.addService) {
                    showAddService = true
                }
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(AppColor.brand)
                .padding(.top, 14)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .sheet(isPresented: $showAddService) {
            AddServiceView()
                .appSheetStyle(showDragIndicator: false)
        }
    }

    private func serviceRow(_ service: MockService) -> some View {
        Card(radius: Radius.cardSmall, padding: 14) {
            HStack {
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
            }
        }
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
