import SwiftUI

/// Alerts feed: today's booking request (the same mock request Home
/// shows, so confirming/declining it here is consistent with doing so
/// there), plus a short list of informational rows. Filter chips
/// actually filter -- "Requests" isolates the request card, "Cancellations"
/// isolates the one cancellation row.
struct NotificationsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedFilter: NotificationFilter?

    private var showsRequestCard: Bool {
        (appState.usesBackend ? !appState.pendingBookings.isEmpty : appState.hasPendingRequest) && (selectedFilter == nil || selectedFilter == .requests)
    }

    private var visibleTodayItems: [NotificationItem] {
        guard !appState.usesBackend else { return [] }
        guard selectedFilter != .requests else { return [] }
        guard let selectedFilter else { return NotificationMocks.todayItems }
        return NotificationMocks.todayItems.filter { $0.filter == selectedFilter }
    }

    private var visibleYesterdayItems: [NotificationItem] {
        !appState.usesBackend && selectedFilter == nil ? NotificationMocks.yesterdayItems : []
    }

    private var hasAnyVisibleContent: Bool {
        showsRequestCard || !visibleTodayItems.isEmpty || !visibleYesterdayItems.isEmpty
    }

    var body: some View {
        NavigationStack {
            feed
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(Strings.Notifications.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            appState.notificationsRead = true
                        } label: {
                            Image(systemName: "checkmark.message")
                        }
                        .accessibilityLabel(Strings.Notifications.markAllRead)
                        .disabled(appState.notificationsRead)
                    }
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var feed: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                filterChips
                    .padding(.top, 14)

                if showsRequestCard || !visibleTodayItems.isEmpty {
                    sectionHeader(appState.usesBackend ? L("bookingPage.requests") : Strings.Notifications.today)
                        .padding(.top, 18)

                    VStack(spacing: 8) {
                        if showsRequestCard {
                            if appState.usesBackend {
                                ForEach(appState.pendingBookings) { BookingRequestCard(booking: $0) }
                            } else { requestCard }
                        }
                        ForEach(visibleTodayItems) { item in
                            notificationRow(item, faded: false)
                        }
                    }
                    .padding(.top, 8)
                }

                if !visibleYesterdayItems.isEmpty {
                    sectionHeader(Strings.Notifications.yesterday)
                        .padding(.top, 18)

                    VStack(spacing: 8) {
                        ForEach(visibleYesterdayItems) { item in
                            notificationRow(item, faded: true)
                        }
                    }
                    .padding(.top, 8)
                }

                if !hasAnyVisibleContent {
                    emptyState
                        .padding(.top, 24)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .refreshable { await appState.refreshWorkspace() }
        .task { if appState.usesBackend { await appState.refreshWorkspace() } }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Text(Strings.Notifications.emptyTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
            Text(L("notifications.emptyShareHint"))
                .font(.system(size: 12.5))
                .foregroundColor(AppColor.textMuted)
                .multilineTextAlignment(.center)
            BookingShareButtons(qrTitle: L("notifications.showQRCode"))
                .padding(.top, 12)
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

    private var filterChips: some View {
        FlowLayout(spacing: 7) {
            PillChip(title: Strings.Notifications.filterAll, isSelected: selectedFilter == nil) {
                selectedFilter = nil
            }
            PillChip(title: Strings.Notifications.filterRequests, isSelected: selectedFilter == .requests) {
                selectedFilter = .requests
            }
            PillChip(title: Strings.Notifications.filterCancellations, isSelected: selectedFilter == .cancellations) {
                selectedFilter = .cancellations
            }
        }
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(AppColor.textMuted)
    }

    private var requestCard: some View {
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
                    PrimaryButton(title: Strings.Notifications.confirm, style: .brand) {
                        appState.hasPendingRequest = false
                        appState.go(to: .schedule)
                    }
                    SecondaryButton(title: Strings.Notifications.decline) {
                        appState.hasPendingRequest = false
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    private func notificationRow(_ item: NotificationItem, faded: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(dotColor(for: item.tone))
                .frame(width: 7, height: 7)
                .padding(.top, 5)
                .opacity(appState.notificationsRead || faded ? 0 : 1)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                Text(item.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textSecondary)
            }

            Spacer()

            Text(item.timestamp)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(AppColor.textMuted)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous))
        .accessibilityValue(appState.notificationsRead || faded ? Strings.Notifications.accessibilityRead : Strings.Notifications.accessibilityUnread)
    }

    private func dotColor(for tone: NotificationTone) -> Color {
        switch tone {
        case .brand: return AppColor.brand
        case .destructive: return AppColor.destructive
        case .neutral: return AppColor.textMuted
        }
    }
}

#Preview {
    NotificationsView().environmentObject(AppState())
}
