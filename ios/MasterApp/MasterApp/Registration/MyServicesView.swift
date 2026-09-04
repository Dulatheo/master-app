import SwiftUI

/// Registration step 4: the service list clients will book from.
struct MyServicesView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(Strings.Registration.back) {
                    appState.go(to: .workplace)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, Spacing.sm)

                Text(Strings.Registration.myServicesTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 20)

                Text(Strings.Registration.myServicesSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                if appState.services.isEmpty {
                    emptyState
                } else {
                    VStack(spacing: 8) {
                        ForEach(appState.services) { service in
                            serviceRow(service)
                        }
                    }
                }

                Button(Strings.Registration.addService) {
                    appState.go(to: .addService)
                }
                .font(.system(size: 12.5, weight: .bold))
                .foregroundColor(AppColor.brand)
                .padding(.top, 14)

                Spacer(minLength: Spacing.xl)

                PrimaryButton(title: Strings.Registration.next, style: .brand) {
                    appState.go(to: .workingHours)
                }
                ProgressDots(total: 5, currentIndex: 3)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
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
                .foregroundColor(Color(hex: 0xCBD8D3))
        )
    }
}

#Preview {
    MyServicesView().environmentObject(AppState())
}
