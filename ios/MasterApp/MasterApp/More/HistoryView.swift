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
        .refreshable { await appState.refreshWorkspace() }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(L("history.title"))
        .navigationBarTitleDisplayMode(.large)
        .sheet(item: Binding(
            get: { selectedID.flatMap { id in all.first { $0.id == id } } },
            set: { selectedID = $0?.id }
        )) { entry in
            HistoryDetailSheet(entry: entry)
                .environmentObject(appState)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
    }

    private var periodPicker: some View {
        HStack(spacing: 4) {
            ForEach(HistoryPeriod.allCases, id: \.self) { item in
                Button { withAnimation(.easeInOut(duration: 0.2)) { period = item } } label: {
                    Text(item.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(period == item ? .white : Color(hex: 0x5B646D))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                        .background(Capsule().fill(period == item ? AppColor.brand : .clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(AppColor.cardBackground))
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

/// Details of one past appointment. A finished visit can be marked as a
/// no-show (after a confirmation step) and a no-show restored as completed.
private struct HistoryDetailSheet: View {
    @EnvironmentObject private var appState: AppState
    let entry: HistoryEntry
    @State private var confirming = false
    @State private var saveFailed = false

    private static let label = Color(hex: 0x5B646D)
    private static let divider = Color(hex: 0xE6ECE9)
    private static let noShowText = Color(hex: 0xB0532F)
    private static let noShowTint = Color(hex: 0xFBEAE3)
    private static let noShowFill = Color(hex: 0xD9653B)

    private var booking: Booking { entry.booking }

    private var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                details.padding(.top, 18)
                if !booking.note.isEmpty {
                    (Text(L("history.detailNote") + " ").fontWeight(.semibold).foregroundColor(AppColor.ink)
                        + Text(booking.note).foregroundColor(Self.label))
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .padding(.top, 12)
                }
                actions.padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .background(Color.white.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: confirming)
        .animation(.easeInOut(duration: 0.2), value: entry.status)
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(booking.clientName)
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.2)
                    .foregroundColor(AppColor.ink)
                if !booking.clientPhone.isEmpty {
                    Text(ContactPhoneFormat.format(booking.clientPhone))
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.textMuted)
                }
            }
            Spacer(minLength: 0)
            Text(entry.status.title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(entry.status.foreground)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Capsule().fill(entry.status.background))
        }
    }

    private var details: some View {
        let style = BookingCalendar.formatStyle.locale(locale)
        let day = "\(booking.start.formatted(style.day().month(.abbreviated))), \(booking.start.formatted(style.weekday(.wide)))"
        let time = "\(BookingCalendar.time(booking.start)) – \(BookingCalendar.time(booking.end)) · \(Strings.Common.minutesShort(booking.minutes))"
        return VStack(spacing: 0) {
            detailRow(L("history.detailService")) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                        .frame(width: 8, height: 8)
                    Text(booking.serviceNames).multilineTextAlignment(.trailing)
                }
            }
            divider
            detailRow(L("history.detailDate")) { Text(day) }
            divider
            detailRow(L("history.detailTime")) { Text(time) }
            divider
            detailRow(L("history.detailPrice")) {
                Text(BookingCalendar.money(booking.price)).fontWeight(.bold).strikethrough(!entry.isDone)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AppColor.screenBackground))
    }

    private var divider: some View { Rectangle().fill(Self.divider).frame(height: 1) }

    private func detailRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundColor(Self.label)
            Spacer(minLength: 0)
            value().fontWeight(.semibold).foregroundColor(AppColor.ink)
        }
        .font(.system(size: 13.5))
        .padding(.vertical, 11)
    }

    @ViewBuilder private var actions: some View {
        switch entry.status {
        case .done where confirming:
            VStack(spacing: 8) {
                Text(String(format: L("history.noShowConfirm"), BookingCalendar.money(booking.price)))
                    .font(.system(size: 13))
                    .foregroundColor(Self.label)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                HStack(spacing: 8) {
                    actionButton(L("history.noShowCancel"), foreground: Self.label, background: AppColor.screenBackground) { confirming = false }
                    actionButton(L("history.noShowYes"), foreground: .white, background: Self.noShowFill) { save(noShow: true) }
                }
            }
        case .done:
            VStack(spacing: 8) {
                Text(L("history.noShowHint"))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                actionButton(L("history.markNoShow"), foreground: Self.noShowText, background: Self.noShowTint) { confirming = true }
            }
        case .noShow:
            actionButton(L("history.restoreDone"), foreground: AppColor.brandTintText, background: AppColor.brandTint) { save(noShow: false) }
        case .cancelled:
            EmptyView()
        }
    }

    private func actionButton(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(background))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(appState.isBusy)
    }

    private func save(noShow: Bool) {
        Task {
            if await appState.setNoShow(id: booking.id, noShow) { confirming = false } else { saveFailed = true }
        }
    }
}

#Preview {
    NavigationStack { HistoryView().environmentObject(AppState()) }
}
