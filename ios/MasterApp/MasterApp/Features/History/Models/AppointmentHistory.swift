import Foundation

enum HistoryPeriod: CaseIterable {
    case week, month, all
    var apiValue: String { switch self { case .week: return "week"; case .month: return "month"; case .all: return "all" } }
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
    var apiValue: String { switch self { case .all: return "all"; case .done: return "done"; case .cancelled: return "cancelled"; case .noShow: return "no_show" } }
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
