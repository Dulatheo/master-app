import SwiftUI

enum HistoryPeriod: CaseIterable {
    case week, month, all
    var title: String {
        switch self {
        case .week: return L("history.periodWeek")
        case .month: return L("history.periodMonth")
        case .all: return L("history.periodAll")
        }
    }
}

enum HistoryFilter: CaseIterable {
    case all, done, cancelled, noShow
    var title: String {
        switch self {
        case .all: return L("history.filterAll")
        case .done: return L("history.filterDone")
        case .cancelled: return L("history.filterCancelled")
        case .noShow: return L("history.filterNoShow")
        }
    }
}

enum HistoryStatus {
    case done, cancelled, noShow

    var title: String {
        switch self {
        case .done: return L("history.statusDone")
        case .cancelled: return L("history.statusCancelled")
        case .noShow: return L("history.statusNoShow")
        }
    }
    var foreground: Color {
        switch self {
        case .done: return AppColor.brandTintText
        case .cancelled: return AppColor.textSecondary
        case .noShow: return Color(hex: 0xB0532F)
        }
    }
    var background: Color {
        switch self {
        case .done: return AppColor.brandTint
        case .cancelled: return Color(hex: 0xF1F3F5)
        case .noShow: return Color(hex: 0xFBEAE3)
        }
    }
}

struct HistoryEntry: Identifiable {
    let booking: Booking
    let status: HistoryStatus
    var id: UUID { booking.id }
    var isDone: Bool { status == .done }
}

/// Past appointments only: finished confirmed visits and cancellations whose
/// start has passed. Unconfirmed requests never become history.
enum AppointmentHistory {
    static func entries(_ bookings: [Booking], cancelled: Set<UUID>, noShow: Set<UUID> = [], period: HistoryPeriod,
                        now: Date = Date(), calendar: Calendar = BookingCalendar.calendar) -> [HistoryEntry] {
        let today = calendar.startOfDay(for: now)
        let from: Date?
        switch period {
        case .week: from = calendar.date(byAdding: .day, value: -6, to: today)
        case .month: from = calendar.date(byAdding: .month, value: -1, to: today)
        case .all: from = nil
        }
        return bookings.compactMap { booking -> HistoryEntry? in
            let isCancelled = cancelled.contains(booking.id)
            guard isCancelled ? booking.start <= now : !booking.isPending && booking.end <= now else { return nil }
            if let from, booking.start < from { return nil }
            let status: HistoryStatus = isCancelled ? .cancelled : noShow.contains(booking.id) ? .noShow : .done
            return HistoryEntry(booking: booking, status: status)
        }.sorted { $0.booking.start > $1.booking.start }
    }

    static func matches(_ entry: HistoryEntry, _ filter: HistoryFilter) -> Bool {
        switch filter {
        case .all: return true
        case .done: return entry.status == .done
        case .cancelled: return entry.status == .cancelled
        case .noShow: return entry.status == .noShow
        }
    }

    /// Only attended visits earn money; cancellations and no-shows do not.
    static func revenue(_ entries: [HistoryEntry]) -> Int {
        entries.filter(\.isDone).reduce(0) { $0 + $1.booking.price }
    }
}

struct HistoryView: View {
    @EnvironmentObject private var appState: AppState
    @State private var period: HistoryPeriod = .month
    @State private var filter: HistoryFilter = .all
    @State private var selectedID: UUID?

    private var entries: [HistoryEntry] {
        AppointmentHistory.entries(appState.bookings, cancelled: appState.cancelledAppointmentIDs,
                                   noShow: appState.noShowAppointmentIDs, period: period)
    }

    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    var body: some View {
        let all = entries
        let shown = all.filter { AppointmentHistory.matches($0, filter) }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                periodPicker
                stats(all)
                filters
                if shown.isEmpty {
                    Text(L("history.empty"))
                        .font(.system(size: 13.5))
                        .foregroundColor(AppColor.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    ForEach(days(shown), id: \.day) { group in
                        dayGroup(group.day, group.items)
                    }
                }
                Text(L("history.pendingHint"))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .refreshable { await appState.loadHistory() }
        .task { await appState.loadHistory() }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(L("history.title"))
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: Binding(get: { selectedID != nil }, set: { if !$0 { selectedID = nil } })) {
            if let selectedID {
                AppointmentDetailSheet(bookingID: selectedID).environmentObject(appState)
            }
        }
    }

    private var periodPicker: some View {
        Picker(L("history.title"), selection: $period.animation(.easeInOut(duration: 0.2))) {
            ForEach(HistoryPeriod.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private func stats(_ all: [HistoryEntry]) -> some View {
        HStack(spacing: 0) {
            stat("\(all.filter(\.isDone).count)", L("history.statDone"))
            Rectangle().fill(Color(hex: 0xEEF2F0)).frame(width: 1)
            stat(AppointmentHistory.revenue(all).formatted(.number.grouping(.automatic)), L("history.statRevenue"))
            Rectangle().fill(Color(hex: 0xEEF2F0)).frame(width: 1)
            stat("\(all.filter { !$0.isDone }.count)", L("history.statCancelled"))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 16)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.system(size: 20, weight: .bold))
                .foregroundColor(AppColor.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(AppColor.textMuted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(HistoryFilter.allCases, id: \.self) { item in
                    Button { filter = item } label: {
                        Text(item.title)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(filter == item ? .white : Color(hex: 0x5B646D))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(Capsule().fill(filter == item ? AppColor.ink : AppColor.cardBackground))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func days(_ entries: [HistoryEntry]) -> [(day: Date, items: [HistoryEntry])] {
        let calendar = BookingCalendar.calendar
        var result: [(day: Date, items: [HistoryEntry])] = []
        for entry in entries {
            let day = calendar.startOfDay(for: entry.booking.start)
            if result.last?.day == day { result[result.count - 1].items.append(entry) } else { result.append((day, [entry])) }
        }
        return result
    }

    private func dayGroup(_ day: Date, _ items: [HistoryEntry]) -> some View {
        let total = AppointmentHistory.revenue(items)
        let style = BookingCalendar.formatStyle.locale(Self.locale)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(day.formatted(style.day().month(.abbreviated))), \(day.formatted(style.weekday(.wide)))")
                    .font(.system(size: 10.5, weight: .semibold))
                    .tracking(1)
                    .textCase(.uppercase)
                Spacer()
                if total > 0 {
                    Text(BookingCalendar.money(total)).font(.system(size: 11.5, weight: .semibold))
                }
            }
            .foregroundColor(AppColor.textMuted)
            .padding(.horizontal, 4)
            .padding(.top, 6)

            VStack(spacing: 0) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, entry in
                    Button { selectedID = entry.id } label: { row(entry) }
                        .buttonStyle(.plain)
                    if index < items.count - 1 { Rectangle().fill(Color(hex: 0xF1F5F3)).frame(height: 1) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
        }
    }

    private func row(_ entry: HistoryEntry) -> some View {
        let booking = entry.booking
        return HStack(spacing: 12) {
            Text(BookingCalendar.time(booking.start))
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(AppColor.ink)
                .frame(width: 46)
            RoundedRectangle(cornerRadius: 2)
                .fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: 2) {
                Text(booking.clientName)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                    .lineLimit(1)
                Text(booking.serviceNames)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 4) {
                Text(BookingCalendar.money(booking.price))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                    .strikethrough(!entry.isDone)
                Text(entry.status.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(entry.status.foreground)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(entry.status.background))
            }
            .fixedSize()
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .opacity(entry.isDone ? 1 : 0.75)
    }
}

#Preview {
    NavigationStack { HistoryView().environmentObject(AppState()) }
}
