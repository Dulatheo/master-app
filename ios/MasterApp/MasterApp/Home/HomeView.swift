import SwiftUI

/// Main dashboard: today's stats, the newest booking request, and the
/// rest of today's appointments -- or an empty state pointing new
/// masters at their booking link.
struct HomeView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showNewRequest = true

    private let hasAppointmentsToday = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                if hasAppointmentsToday {
                    statsRow
                        .padding(.top, 14)
                }

                if showNewRequest {
                    newRequestCard
                        .padding(.top, 16)
                }

                if hasAppointmentsToday {
                    todaySection
                        .padding(.top, 16)
                } else {
                    emptyState
                        .padding(.top, 16)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, 90)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: Strings.Home.addClient, style: .dark) {
                appState.openNewAppointment(from: .home)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.sm)
            .background(AppColor.screenBackground)
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(HomeMocks.dateLabel.uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(AppColor.textSecondary)
                Text("\(Strings.Home.greeting), \(HomeMocks.masterFirstName)")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundColor(AppColor.ink)
            }
            Spacer()
            Text(HomeMocks.masterInitials)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 46, height: 46)
                .background(AppColor.brand)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            Card(radius: Radius.cardLarge, background: AppColor.brand) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.Home.clientsStat.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(.white.opacity(0.75))
                    Text("\(HomeMocks.clientsToday)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                    Text(HomeMocks.clientsTodayRevenue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Card(radius: Radius.cardLarge) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.Home.untilVisitStat.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.textSecondary)
                    Text("\(HomeMocks.minutesUntilNext)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(AppColor.brand)
                    Text(Strings.Home.minutes)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var newRequestCard: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(Strings.Home.newRequest.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.brand)
                    Spacer()
                    Text(HomeMocks.newRequestDateTime)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }

                Text(HomeMocks.newRequestClientName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 9)

                Text(HomeMocks.newRequestService)
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    PrimaryButton(title: Strings.Home.confirm, style: .brand) {
                        showNewRequest = false
                        appState.go(to: .schedule)
                    }
                    SecondaryButton(title: Strings.Home.decline) {
                        showNewRequest = false
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline) {
                Text(Strings.Home.todayAppointments)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AppColor.ink)
                Spacer()
                Text(Strings.Home.all)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(AppColor.brand)
            }

            VStack(spacing: 8) {
                ForEach(HomeMocks.todayAppointments) { appointment in
                    appointmentRow(appointment)
                }
            }

            if HomeMocks.moreAppointmentsCount > 0 {
                Text(Strings.Home.moreToday(count: HomeMocks.moreAppointmentsCount, time: HomeMocks.moreAppointmentsTime))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
            }
        }
    }

    private func appointmentRow(_ appointment: TodayAppointment) -> some View {
        Card(radius: Radius.cardSmall, padding: 11) {
            HStack(spacing: 12) {
                Text(appointment.time)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AppColor.brand)
                    .frame(width: 52, height: 52)
                    .background(AppColor.brandTint)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(appointment.name)
                        .font(AppFont.rowTitle)
                        .foregroundColor(AppColor.ink)
                    Text("\(appointment.service) · \(appointment.duration)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }

                Spacer()

                Text(appointment.price)
                    .font(AppFont.rowTitle)
                    .foregroundColor(AppColor.ink)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(AppColor.placeholderStripeLighter)
                .frame(height: 140)

            Text(Strings.Home.emptyTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text(Strings.Home.emptySubtitle)
                .font(.system(size: 13))
                .foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 8) {
                PrimaryButton(title: Strings.Home.shareLink, style: .brand) {
                    appState.go(to: .more)
                }
                SecondaryButton(title: Strings.Home.showQRCode) {
                    appState.go(to: .more)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

#Preview {
    HomeView().environmentObject(AppState())
}
