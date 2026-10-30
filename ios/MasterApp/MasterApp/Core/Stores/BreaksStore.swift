import Foundation

/// The schedule's breaks, shared by the Schedule, Home and the bookings store: the master's own
/// breaks, and the "break after the visit" that follows a booking. They live apart from the
/// bookings so cancelling a booking can free its break without the two stores knowing each other.
@MainActor
final class BreaksStore: ObservableObject {
    @Published private(set) var breaks: [ScheduleBreak] = []

    func contains(id: UUID) -> Bool { breaks.contains { $0.id == id } }

    func add(_ item: ScheduleBreak) { breaks.append(item) }

    /// The breaks that follow the given bookings, each with the booking as its parent.
    func addChildren(of bookings: [Booking], minutes: Int) {
        breaks += bookings.map { ScheduleBreak(start: $0.end, minutes: minutes, parentID: $0.id) }
    }

    /// A cancelled booking frees the break that followed it.
    func removeChildren(of bookingID: UUID) {
        breaks.removeAll { $0.parentID == bookingID }
    }

    /// Every break except the one that follows [bookingID]: what a restored booking must not overlap.
    func intervals(excludingChildrenOf bookingID: UUID) -> [DateInterval] {
        breaks.filter { $0.parentID != bookingID }.map(\.interval)
    }

    /// Puts a restored booking's own break back, once.
    func restoreChild(of booking: Booking) {
        guard booking.bufferMinutes > 0, !breaks.contains(where: { $0.parentID == booking.id }) else { return }
        breaks.append(ScheduleBreak(start: booking.end, minutes: booking.bufferMinutes, parentID: booking.id))
    }

    /// The day's breaks are replaced by the ones in [events]; breaks of other days stay.
    func replaceDay(_ day: String, events: [BackendEvent]) {
        breaks.removeAll { BackendDate.day($0.start) == day }
        for event in events where event.kind == "break" {
            breaks.append(ScheduleBreak(id: event.id, start: event.start, minutes: Int(event.end.timeIntervalSince(event.start) / 60)))
        }
    }

    func reset() { breaks = [] }
}
