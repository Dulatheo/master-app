import SwiftUI

/// Alerts feed. With a server, the rows are the same pending requests and
/// cancellations Android shows, loaded a page at a time. Without a server,
/// the preview keeps the local sample rows.
struct NotificationsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedFilter: NotificationFilter?
    @State private var items: [BackendNotification] = []
    @State private var nextCursor: String?
    @State private var unreadCount = 0
    @State private var loadedFilter: String?
    @State private var loadError: String?
    @State private var loadingMore = false
    @State private var generation = 0

    private var apiFilter: String {
        switch selectedFilter {
        case .requests: return "requests"
        case .cancellations: return "cancellations"
        case nil: return "all"
        }
    }

    private var feedKey: String {
        guard appState.usesBackend else { return "preview" }
        let bookings = appState.bookings.map { "\($0.id.uuidString):\($0.isPending)" }.sorted().joined(separator: ",")
        let cancelled = appState.cancelledAppointmentIDs.map(\.uuidString).sorted().joined(separator: ",")
        return "\(apiFilter)|\(bookings)|\(cancelled)"
    }

    private var showsRequestCard: Bool {
        appState.hasPendingRequest && (selectedFilter == nil || selectedFilter == .requests)
    }

    private var visibleTodayItems: [NotificationItem] {
        guard selectedFilter != .requests else { return [] }
        guard let selectedFilter else { return NotificationMocks.todayItems }
        return NotificationMocks.todayItems.filter { $0.filter == selectedFilter }
    }

    private var visibleYesterdayItems: [NotificationItem] {
        selectedFilter == nil ? NotificationMocks.yesterdayItems : []
    }

    private var hasPreviewContent: Bool {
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
                            if appState.usesBackend { Task { await markAllRead() } } else { appState.notificationsRead = true }
                        } label: {
                            Image(systemName: "checkmark.message")
                        }
                        .accessibilityLabel(Strings.Notifications.markAllRead)
                        .disabled(appState.usesBackend ? unreadCount == 0 : appState.notificationsRead)
                    }
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var feed: some View {
        ScrollView {
            if appState.usesBackend {
                LazyVStack(alignment: .leading, spacing: 8) {
                    filterChips.padding(.top, 14)
                    if loadedFilter == apiFilter && items.isEmpty && loadError == nil {
                        emptyState.padding(.top, 24)
                    }
                    if let loadError, items.isEmpty {
                        Text(loadError)
                            .font(.system(size: 13))
                            .foregroundColor(AppColor.textSecondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 24)
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        notificationCard(item)
                            .onAppear {
                                guard index == prefetchIndex, nextCursor != nil else { return }
                                Task { await loadMore() }
                            }
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    filterChips.padding(.top, 14)
                    previewList
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
            }
        }
        .refreshable { await reloadFromServer() }
        .task(id: feedKey) { await reloadFromServer() }
    }

    /// The 12th row of the latest page of 20. Seeing it loads the next page.
    private var prefetchIndex: Int {
        items.count >= 12 ? ((items.count - 1) / 20) * 20 + 11 : -1
    }

    private func notificationCard(_ item: BackendNotification) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            if item.readAt == nil {
                Circle().fill(AppColor.brand).frame(width: 6, height: 6)
            }
            Text(label(for: item))
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(AppColor.textMuted)
            if item.kind == "booking_request" && item.event.status == "pending" {
                BookingRequestCard(booking: booking(from: item.event))
            } else {
                visitSummary(item.event)
            }
        }
    }

    @ViewBuilder
    private var previewList: some View {
        if showsRequestCard || !visibleTodayItems.isEmpty {
            sectionHeader(Strings.Notifications.today)
                .padding(.top, 18)
            VStack(spacing: 8) {
                if showsRequestCard { requestCard }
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
        if !hasPreviewContent {
            emptyState.padding(.top, 24)
        }
    }

    private func reloadFromServer() async {
        guard appState.usesBackend, let backend = appState.backend else { return }
        let filter = apiFilter
        generation += 1
        let token = generation
        if loadedFilter != filter {
            items = []
            nextCursor = nil
        }
        do {
            let page: NotificationPage = try await backend.get("notifications?filter=\(filter)&limit=20")
            guard token == generation else { return }
            items = page.items
            nextCursor = page.nextCursor
            unreadCount = page.unreadCount
            loadedFilter = filter
            loadError = nil
        } catch {
            guard token == generation else { return }
            loadError = error.localizedDescription
            loadedFilter = filter
        }
    }

    private func loadMore() async {
        guard let cursor = nextCursor, let backend = appState.backend, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        let token = generation
        let filter = apiFilter
        let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? cursor
        do {
            let page: NotificationPage = try await backend.get("notifications?filter=\(filter)&limit=20&cursor=\(encoded)")
            guard token == generation else { return }
            let known = Set(items.map(\.id))
            items.append(contentsOf: page.items.filter { !known.contains($0.id) })
            nextCursor = page.nextCursor
            unreadCount = page.unreadCount
        } catch {
            guard token == generation else { return }
            loadError = error.localizedDescription
        }
    }

    private func markAllRead() async {
        guard let backend = appState.backend else { return }
        do {
            let _: EmptyResponse = try await backend.send("notifications/read", method: "PUT", body: [String: String]())
            unreadCount = 0
            items = items.map { var copy = $0; if copy.readAt == nil { copy.readAt = Date() }; return copy }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func label(for item: BackendNotification) -> String {
        switch item.kind {
        case "request_cancelled": return L("notifications.requestCancelled")
        case "booking_cancelled": return L("notifications.bookingCancelled")
        default: return item.event.status == "pending" ? L("notifications.bookingRequest") : L("notifications.clientBooked")
        }
    }

    private func booking(from event: BackendEvent) -> Booking {
        Booking(id: event.id, clientName: event.clientName ?? "", clientPhone: event.clientPhone ?? "", start: event.start,
            services: event.services.map(\.bookingService), note: event.note, remindClient: event.remindClient,
            isPending: true, workplace: event.workplace, createdAt: event.createdAt, customerNote: event.customerNote ?? "")
    }

    private func visitSummary(_ event: BackendEvent) -> some View {
        let minutes = max(0, Int(event.end.timeIntervalSince(event.start) / 60))
        return Card(radius: Radius.cardSmall) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(BookingCalendar.time(event.start)) – \(BookingCalendar.time(event.end))")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AppColor.ink)
                Text(BookingCalendar.display(event.start, date: .abbreviated, time: .omitted))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
                Text(event.kind == "break" ? L("schedule.breakLabel") : (event.clientName ?? ""))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                if !event.services.isEmpty {
                    Text(event.services.map(\.name).joined(separator: " · ") + " · \(minutes) " + L("home.minutes"))
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.textSecondary)
                }
                if let place = event.workplace, !place.label.isEmpty {
                    Text(place.label).font(.system(size: 13)).foregroundColor(AppColor.textSecondary)
                }
                if !event.note.isEmpty {
                    Text(event.note).font(.system(size: 13)).foregroundColor(AppColor.textSecondary).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
