import Foundation

/// Free start times for a visit, calculated locally. The server has its own check; this one serves
/// the mock session and the schedule's local rules.
///
/// The visit and the break after it are judged by different lists on purpose:
/// - the visit must avoid [visitBusy] (bookings, breaks and, in the mock session, the sample events)
///   and must fit the working hours;
/// - the break after it is checked only against [bufferBusy] (bookings and breaks), never against
///   the sample events, the working hours or the regular breaks.
enum FreeSlots {
    /// Free starts of a visit of [minutes]; with [buffer], the break after it has to be free too.
    /// [intervals] are the day's work intervals when the profile has them; nil means the weekly hours decide.
    static func starts(on date: Date, minutes: Int, buffer: Int = 0, now: Date, isClosed: Bool,
                       hours: BookingHours, intervals: [WorkInterval]?,
                       visitBusy: [DateInterval], bufferBusy: [DateInterval]) -> [Date] {
        let starts = visitStarts(on: date, minutes: minutes, now: now, isClosed: isClosed, hours: hours,
                                 intervals: intervals, busy: visitBusy)
        guard buffer > 0 else { return starts }
        return starts.filter { start in
            let from = start.addingTimeInterval(Double(minutes * 60)), to = from.addingTimeInterval(Double(buffer * 60))
            return !bufferBusy.contains { $0.start < to && $0.end > from }
        }
    }

    private static func visitStarts(on date: Date, minutes: Int, now: Date, isClosed: Bool, hours: BookingHours,
                                    intervals: [WorkInterval]?, busy: [DateInterval]) -> [Date] {
        guard !isClosed else { return [] }
        if let intervals {
            return intervals.flatMap { interval -> [Date] in
                guard minutes > 0, interval.end - interval.start >= minutes else { return [] }
                return stride(from: interval.start, through: interval.end - minutes, by: 15).compactMap { minute in
                    guard let start = BookingCalendar.date(on: date, minute: minute), start > now else { return nil }
                    let end = start.addingTimeInterval(Double(minutes * 60))
                    guard !busy.contains(where: { $0.start < end && $0.end > start }) else { return nil }
                    return start
                }
            }
        }
        return BookingCalendar.availableStarts(on: date, minutes: minutes, hours: hours, busy: busy, now: now)
    }
}
