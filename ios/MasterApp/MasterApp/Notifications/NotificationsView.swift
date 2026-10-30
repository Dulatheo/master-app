import SwiftUI

/// Alerts feed. With a server, the rows are the client's requests and
/// cancellations, loaded a page at a time. Without a server, the preview
/// keeps the local sample rows.
struct NotificationsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedFilter: NotificationFilter?
    @State private var items: [BackendNotification] = []
    @State private var nextCursor: String?
    @State private var unreadCount = 0
    @State private var pendingCount = 0
    @State private var loadedFilter: String?
    @State private var loadError: String?
    @State private var loading = false
    @State private var loadingMore = false
    @State private var acting = false
    @State private var generation = 0
    @State private var declining: BackendNotification?
    @State private var previewDecline = false

    private var apiFilter: String {
        switch selectedFilter {
        case .requests: return "requests"
        case .cancellations: return "cancellations"
        case nil: return "all"
        }
    }

    private var autoConfirm: Bool { appState.bookingSettingsStore.bookingPage?.autoConfirm == true }

    private var feedKey: String {
        guard appState.usesBackend else { return "preview" }
        let bookings = appState.bookings.map { "\($0.id.uuidString):\($0.isPending)" }.sorted().joined(separator: ",")
        let cancelled = appState.cancelledAppointmentIDs.map(\.uuidString).sorted().joined(separator: ",")
        return "\(apiFilter)|\(bookings)|\(cancelled)|\(autoConfirm)"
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

    /// The 12th row of the latest page of 20. Seeing it loads the next page.
    private var prefetchIndex: Int {
        items.count >= 12 ? ((items.count - 1) / 20) * 20 + 11 : -1
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 0) {
                filterChips
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .padding(.bottom, 14)
                ScrollView {
                    if appState.usesBackend {
                        backendFeed
                    } else {
                        previewList
                            .padding(.horizontal, 16)
                            .padding(.bottom, 16)
                    }
                }
                .refreshable { await reloadFromServer() }
            }
            .background(AppColor.screenBackground.ignoresSafeArea())
            .navigationTitle(Strings.Notifications.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .task(id: feedKey) {
                guard appState.screen == .notifications else { return }
                await appState.bookingSettingsStore.loadPage()
                await reloadFromServer()
            }
            .onChange(of: appState.screen) { screen in
                guard screen == .notifications else { return }
                Task { await reloadFromServer() }
            }
            .alert(String(format: L("request.declineConfirm"), declining?.event.clientName ?? ""),
                   isPresented: Binding(get: { declining != nil }, set: { if !$0 { declining = nil } }),
                   presenting: declining) { item in
                Button(L("registration.cancel"), role: .cancel) {}
                Button(L("notifications.decline"), role: .destructive) {
                    Task { await decide(item, confirm: false) }
                }
            }
            .alert(String(format: L("request.declineConfirm"), HomeMocks.newRequestClientName), isPresented: $previewDecline) {
                Button(L("registration.cancel"), role: .cancel) {}
                Button(L("notifications.decline"), role: .destructive) { appState.hasPendingRequest = false }
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var filterChips: some View {
        HStack(spacing: 7) {
            filterPill(L("notifications.filterAll"), selected: selectedFilter == nil, count: 0) { selectedFilter = nil }
            filterPill(autoConfirm ? L("notifications.filterBookings") : L("notifications.filterRequests"), selected: selectedFilter == .requests, count: autoConfirm ? 0 : pendingCount) {
                selectedFilter = .requests
            }
            filterPill(L("notifications.filterCancellations"), selected: selectedFilter == .cancellations, count: 0) {
                selectedFilter = .cancellations
            }
            Spacer(minLength: 0)
        }
    }

    private func filterPill(_ title: String, selected: Bool, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(title)
                if count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(selected ? AppColor.brand : .white)
                        .frame(minWidth: 18, minHeight: 18)
                        .padding(.horizontal, 5)
                        .background(selected ? Color.white : AppColor.brand, in: Capsule())
                }
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(selected ? .white : Color(hex: 0x5B646D))
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(selected ? AppColor.brand : Color.white, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var backendFeed: some View {
        LazyVStack(alignment: .leading, spacing: 8) {
            if items.isEmpty && loadError == nil && (loading || loadedFilter != apiFilter) {
                ProgressView()
                    .tint(AppColor.brand)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            } else if loadedFilter == apiFilter && items.isEmpty && loadError == nil {
                Text(L("notifications.emptyTitle"))
                    .font(.system(size: 14))
                    .foregroundColor(AppColor.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 60)
            }
            if let loadError, items.isEmpty {
                Text(loadError)
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 24)
            }
            ForEach(Array(dayGroups.enumerated()), id: \.element.id) { groupIndex, group in
                Text(group.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1.05)
                    .foregroundColor(AppColor.textMuted)
                    .padding(.horizontal, 4)
                    .padding(.top, groupIndex == 0 ? 0 : 8)
                    .padding(.bottom, 0)
                ForEach(group.rows) { row in
                    notificationCard(row.item)
                        .onAppear {
                            guard row.index == prefetchIndex, nextCursor != nil else { return }
                            Task { await loadMore() }
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var dayGroups: [NotificationDayGroup] {
        let calendar = BookingCalendar.calendar
        var order: [String] = []
        var buckets: [String: [NotificationFeedRow]] = [:]
        for (index, item) in items.enumerated() {
            let title = dayTitle(item.createdAt, calendar: calendar)
            if buckets[title] == nil { order.append(title) }
            buckets[title, default: []].append(NotificationFeedRow(index: index, item: item))
        }
        return order.map { NotificationDayGroup(id: $0, title: $0, rows: buckets[$0] ?? []) }
    }

    private func notificationCard(_ item: BackendNotification) -> some View {
        let style = notificationStyle(item)
        let strike = item.kind != "booking_request"
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                calendarGlyph(cancel: style.cancelIcon, background: style.iconBackground, foreground: style.iconForeground)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(L(style.title))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(style.titleColor)
                        Spacer(minLength: 8)
                        Text(ago(item.createdAt))
                            .font(.system(size: 12))
                            .foregroundColor(AppColor.textMuted)
                        if item.readAt == nil {
                            Circle().fill(AppColor.brand).frame(width: 7, height: 7)
                        }
                    }
                    Text(item.event.clientName ?? "")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(AppColor.ink)
                    let services = item.event.services.map(\.name).joined(separator: " · ")
                    if !services.isEmpty {
                        Text(services)
                            .font(.system(size: 13))
                            .foregroundColor(Color(hex: 0x5B646D))
                            .strikethrough(strike)
                    }
                    Text(whenLine(item))
                        .font(.system(size: 12.5))
                        .foregroundColor(AppColor.textSecondary)
                        .strikethrough(strike)
                }
            }
            if style.actions {
                HStack(spacing: 8) {
                    decisionButton(L("notifications.decline"), background: AppColor.screenBackground, foreground: Color(hex: 0x5B646D)) {
                        declining = item
                    }
                    .disabled(acting || appState.isBusy)
                    decisionButton(L("notifications.confirm"), background: AppColor.brand, foreground: .white) {
                        Task { await decide(item, confirm: true) }
                    }
                    .disabled(acting || appState.isBusy || item.event.start <= Date())
                }
            }
            if let status = style.status {
                Text(L(status))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(style.statusForeground)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(style.statusBackground, in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func decisionButton(_ title: String, background: Color, foreground: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func calendarGlyph(cancel: Bool, background: Color, foreground: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(background)
            Canvas { context, size in
                let scale = size.width / 22
                var path = Path()
                path.addRoundedRect(in: CGRect(x: 3 * scale, y: 4.5 * scale, width: 16 * scale, height: 15 * scale), cornerSize: CGSize(width: 3 * scale, height: 3 * scale))
                path.move(to: CGPoint(x: 3 * scale, y: 9.4 * scale))
                path.addLine(to: CGPoint(x: 19 * scale, y: 9.4 * scale))
                path.move(to: CGPoint(x: 7.5 * scale, y: 2.6 * scale))
                path.addLine(to: CGPoint(x: 7.5 * scale, y: 6 * scale))
                path.move(to: CGPoint(x: 14.5 * scale, y: 2.6 * scale))
                path.addLine(to: CGPoint(x: 14.5 * scale, y: 6 * scale))
                if cancel {
                    path.move(to: CGPoint(x: 9 * scale, y: 12.5 * scale))
                    path.addLine(to: CGPoint(x: 13 * scale, y: 16.5 * scale))
                    path.move(to: CGPoint(x: 13 * scale, y: 12.5 * scale))
                    path.addLine(to: CGPoint(x: 9 * scale, y: 16.5 * scale))
                } else {
                    path.move(to: CGPoint(x: 11 * scale, y: 12 * scale))
                    path.addLine(to: CGPoint(x: 11 * scale, y: 17 * scale))
                    path.move(to: CGPoint(x: 8.5 * scale, y: 14.5 * scale))
                    path.addLine(to: CGPoint(x: 13.5 * scale, y: 14.5 * scale))
                }
                context.stroke(path, with: .color(foreground), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 20, height: 20)
        }
        .frame(width: 38, height: 38)
    }

    private func notificationStyle(_ item: BackendNotification) -> NotificationVisual {
        let neutral = Color(hex: 0x7B848D)
        switch item.kind {
        case "request_cancelled":
            return NotificationVisual(title: "notifications.requestCancelled", titleColor: neutral, iconBackground: Color(hex: 0xEEF1F0), iconForeground: neutral, cancelIcon: true, actions: false, status: nil, statusBackground: AppColor.screenBackground, statusForeground: neutral)
        case "booking_cancelled":
            return NotificationVisual(title: "notifications.bookingCancelled", titleColor: Color(hex: 0xB0532F), iconBackground: Color(hex: 0xFBEAE3), iconForeground: Color(hex: 0xC0603A), cancelIcon: true, actions: false, status: "notifications.slotFreed", statusBackground: AppColor.screenBackground, statusForeground: neutral)
        default:
            let declined = item.event.status == "cancelled"
            let confirmed = item.event.status != "pending" && !declined
            let automatic = autoConfirm && !declined
            let positive = automatic || confirmed
            return NotificationVisual(
                title: automatic ? "notifications.clientBooked" : "notifications.bookingRequest",
                titleColor: AppColor.brandDark, iconBackground: AppColor.brandTint, iconForeground: AppColor.brand, cancelIcon: false,
                actions: item.event.status == "pending" && !autoConfirm,
                status: automatic ? "notifications.autoConfirmed" : confirmed ? "notifications.confirmed" : declined ? "notifications.declined" : nil,
                statusBackground: positive ? AppColor.brandTint : AppColor.screenBackground,
                statusForeground: positive ? AppColor.brandDark : neutral
            )
        }
    }

    /// The language chosen in More, so dates follow the app and not the phone region.
    private var appLocale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    private func dayTitle(_ date: Date, calendar: Calendar) -> String {
        if calendar.isDateInToday(date) { return L("notifications.today").uppercased(with: appLocale) }
        if calendar.isDateInYesterday(date) { return L("notifications.yesterday").uppercased(with: appLocale) }
        return date.formatted(Date.FormatStyle().day().month(.wide).locale(appLocale)).uppercased(with: appLocale)
    }

    private func ago(_ date: Date) -> String {
        let calendar = BookingCalendar.calendar
        if !calendar.isDateInToday(date) { return BookingCalendar.time(date) }
        let minutes = max(1, Int(Date().timeIntervalSince(date) / 60))
        if minutes < 60 { return String(format: L("notifications.minutesAgo"), minutes) }
        return String(format: L("notifications.hoursAgo"), minutes / 60)
    }

    private func whenLine(_ item: BackendNotification) -> String {
        let start = item.event.start
        let formatter = DateFormatter()
        formatter.locale = appLocale
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EE"
        let weekday = formatter.string(from: start).replacingOccurrences(of: ".", with: "").lowercased()
        formatter.dateFormat = "d MMMM"
        let date = formatter.string(from: start)
        let price = item.kind == "booking_request" ? item.event.services.reduce(0) { $0 + $1.priceMinor } : 0
        let cost = price > 0 ? " · \(BookingCalendar.money(price / 100))" : ""
        return "\(weekday) \(date) · \(BookingCalendar.time(start)) – \(BookingCalendar.time(item.event.end))\(cost)"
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
        loading = true
        defer { if token == generation { loading = false } }
        do {
            let page: NotificationPage = try await backend.get("notifications?filter=\(filter)&limit=20")
            guard token == generation else { return }
            items = page.items
            nextCursor = page.nextCursor
            unreadCount = page.unreadCount
            pendingCount = page.pendingCount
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
            pendingCount = page.pendingCount
        } catch {
            guard token == generation else { return }
            loadError = error.localizedDescription
        }
    }

    private func decide(_ item: BackendNotification, confirm: Bool) async {
        guard let backend = appState.backend, !acting else { return }
        acting = true
        defer { acting = false }
        let wasPending = item.event.status == "pending"
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index].event.status = confirm ? "scheduled" : "cancelled"
            if wasPending { pendingCount = max(0, pendingCount - 1) }
        }
        do {
            let action = confirm ? "confirm" : "cancel"
            let _: EmptyResponse = try await backend.send("bookings/\(item.event.id.uuidString)/\(action)", method: "PUT", body: [String: String]())
            let name = item.event.clientName ?? ""
            if confirm {
                SuccessBanner.show(L("notifications.confirmedToast").replacingOccurrences(of: "%@", with: name))
            } else {
                SuccessBanner.show(L("notifications.declinedToast"))
            }
            await appState.refreshWorkspace()
        } catch {
            loadError = error.localizedDescription
            await reloadFromServer()
        }
    }

    @ViewBuilder
    private var previewList: some View {
        if showsRequestCard || !visibleTodayItems.isEmpty {
            previewHeader(Strings.Notifications.today).padding(.top, 4)
            VStack(spacing: 8) {
                if showsRequestCard { previewRequest }
                ForEach(visibleTodayItems) { item in previewRow(item, faded: false) }
            }
            .padding(.top, 8)
        }
        if !visibleYesterdayItems.isEmpty {
            previewHeader(Strings.Notifications.yesterday).padding(.top, 18)
            VStack(spacing: 8) {
                ForEach(visibleYesterdayItems) { item in previewRow(item, faded: true) }
            }
            .padding(.top, 8)
        }
        if !hasPreviewContent {
            Text(L("notifications.emptyTitle"))
                .font(.system(size: 14))
                .foregroundColor(AppColor.textMuted)
                .frame(maxWidth: .infinity)
                .padding(.top, 60)
        }
    }

    private func previewHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10.5, weight: .semibold))
            .tracking(1.05)
            .foregroundColor(AppColor.textMuted)
    }

    private var previewRequest: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L("notifications.bookingRequest")).font(.system(size: 12, weight: .semibold)).foregroundColor(AppColor.brandDark)
            Text(HomeMocks.newRequestClientName).font(.system(size: 15, weight: .semibold))
            Text(HomeMocks.newRequestService).font(.system(size: 13)).foregroundColor(Color(hex: 0x5B646D))
            Text(HomeMocks.newRequestDateTime).font(.system(size: 12.5)).foregroundColor(AppColor.textSecondary)
            HStack(spacing: 8) {
                decisionButton(L("notifications.decline"), background: AppColor.screenBackground, foreground: Color(hex: 0x5B646D)) { previewDecline = true }
                decisionButton(L("notifications.confirm"), background: AppColor.brand, foreground: .white) {
                    appState.hasPendingRequest = false
                    appState.go(to: .schedule)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    private func previewRow(_ item: NotificationItem, faded: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(item.tone == .destructive ? AppColor.destructive : item.tone == .brand ? AppColor.brand : AppColor.textMuted).frame(width: 7, height: 7).padding(.top, 6)
                .opacity(appState.notificationsRead || faded ? 0 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                Text(item.subtitle).font(.system(size: 13)).foregroundColor(Color(hex: 0x5B646D))
            }
            Spacer()
            Text(item.timestamp).font(.system(size: 12)).foregroundColor(AppColor.textMuted)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 15)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

private struct NotificationFeedRow: Identifiable {
    let index: Int
    let item: BackendNotification
    /// Includes the read flag so a later response removes the unread dot for the same row.
    var id: String { "\(item.id.uuidString)-\(item.readAt == nil)" }
}

private struct NotificationDayGroup: Identifiable {
    let id: String
    let title: String
    let rows: [NotificationFeedRow]
}

private struct NotificationVisual {
    let title: String
    let titleColor: Color
    let iconBackground: Color
    let iconForeground: Color
    let cancelIcon: Bool
    let actions: Bool
    let status: String?
    let statusBackground: Color
    let statusForeground: Color
}

#Preview {
    NotificationsView().appEnvironment(AppState())
}
