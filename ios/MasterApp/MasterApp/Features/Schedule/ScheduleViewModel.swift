import Combine
import SwiftUI

/// The quick-create sheet over the calendar timeline: its draft, the queries that decide which
/// minutes can be picked, and the save. A booking goes through NewAppointmentStore and a break
/// through ScheduleStore; this ViewModel owns only the draft and the toast that follows. It also
/// hands the Schedule screens the day's data from the stores.
@MainActor
final class ScheduleViewModel: ObservableObject {
    /// Draft values are sent for saving only when Create is confirmed.
    @Published var timelineDraft: TimelineDraft?
    /// "+" in the Schedule header (calendar mode): open the sheet on the next free hour.
    @Published var timelineQuickCreate = false

    private let schedule: ScheduleStore
    private let newAppointment: NewAppointmentStore
    private let bookings: BookingsStore
    private let breaks: BreaksStore
    private var scheduleChanges: AnyCancellable?
    private var bookingsChanges: AnyCancellable?
    private var breaksChanges: AnyCancellable?

    init(schedule: ScheduleStore, newAppointment: NewAppointmentStore, bookings: BookingsStore, breaks: BreaksStore) {
        self.schedule = schedule
        self.newAppointment = newAppointment
        self.bookings = bookings
        self.breaks = breaks
        scheduleChanges = schedule.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        bookingsChanges = bookings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        breaksChanges = breaks.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: Day data

    var isRemote: Bool { schedule.isRemote }

    /// The day the Schedule tab shows.
    var scheduleDate: Date {
        get { schedule.scheduleDate }
        set { schedule.scheduleDate = newValue }
    }

    var timelineHighlight: UUID? { schedule.timelineHighlight }
    var dayLoadFailed: String? { schedule.dayLoadFailed }
    var bookingHours: BookingHours { schedule.bookingHours }
    /// The services the master offers, for the sheet's service picker.
    var catalog: [MockService] { newAppointment.catalog }

    func isDayClosed(_ date: Date) -> Bool { schedule.isDayClosed(date) }
    func hasLoadedDay(_ date: Date) -> Bool { schedule.hasLoadedDay(date) }
    func scheduleEntries(on date: Date, includeInactive: Bool = false) -> [ScheduleEntry] {
        schedule.scheduleEntries(on: date, includeInactive: includeInactive)
    }
    func timelineRange(on date: Date) -> Range<Int>? { schedule.timelineRange(on: date) }
    func regularBreaks(on date: Date) -> [Range<Int>] { schedule.regularBreaks(on: date) }

    func loadDay(_ date: Date) async { await schedule.loadDay(date) }
    func loadClosedDays() async { await schedule.loadClosedDays() }
    func saveDayClosed(_ date: Date, closed: Bool) async -> Bool { await schedule.saveDayClosed(date, closed: closed) }

    // MARK: Timeline queries

    /// Bookings and breaks overlapping start..<end, as "Асем Есилбаева 10:00–11:45" / "перерыв 14:00–15:00".
    func timelineConflicts(on day: Date, start: Int, end: Int) -> [String] {
        func label(_ s: Int, _ e: Int) -> String { "\(TimelineFormat.time(s))–\(TimelineFormat.time(e))" }
        var result: [String] = []
        for entry in schedule.scheduleEntries(on: day) {
            let parts = entry.time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let s = parts[0] * 60 + parts[1], e = s + entry.durationMinutes
            guard s < end && e > start else { continue }
            result.append(entry.isBreak ? "\(L("timeline.conflictBreak")) \(label(s, e))" : "\(entry.title) \(label(s, e))")
        }
        for gap in schedule.regularBreaks(on: day) where gap.lowerBound < end && gap.upperBound > start {
            result.append("\(L("timeline.conflictBreak")) \(label(gap.lowerBound, gap.upperBound))")
        }
        return result
    }

    /// Minutes before now (today) can't be booked.
    func timelineIsPast(_ day: Date, minute: Int) -> Bool {
        guard let date = BookingCalendar.date(on: day, minute: minute) else { return true }
        return date < Date()
    }

    func openTimelineDraft(day: Date, start: Int) {
        let day = BookingCalendar.calendar.startOfDay(for: day)
        let last = schedule.timelineRange(on: day)?.upperBound ?? start + 60
        timelineDraft = TimelineDraft(day: day, start: start, minutes: max(15, min(60, last - start)))
    }

    /// "+": the first free hour from 12:00 (not in the past), else the first free slot of the day.
    func firstFreeTimelineStart(on day: Date) -> Int? {
        guard let range = schedule.timelineRange(on: day) else { return nil }
        let candidates = Array(stride(from: max(720, range.lowerBound), to: range.upperBound, by: 15))
            + Array(stride(from: range.lowerBound, to: min(720, range.upperBound), by: 15))
        let free = { (s: Int, length: Int) in
            s + length <= range.upperBound && !self.timelineIsPast(day, minute: s)
                && self.timelineConflicts(on: day, start: s, end: s + length).isEmpty
        }
        return candidates.first { free($0, 60) } ?? candidates.first { free($0, 15) }
    }

    // MARK: Save

    /// Saves the draft as a booking or a break; on success closes the sheet,
    /// highlights the new block and shows the dark toast.
    func createFromTimeline(asBreak: Bool) async -> Bool {
        guard var draft = timelineDraft, let startDate = BookingCalendar.date(on: draft.day, minute: draft.start) else { return false }
        draft.isSaving = true
        timelineDraft = draft
        let range = "\(TimelineFormat.time(draft.start)) – \(TimelineFormat.time(draft.end))"
        let when = "\(TimelineFormat.shortDay(draft.day)), \(range)"
        if asBreak {
            guard await schedule.saveBreak(start: startDate, minutes: draft.minutes) else { timelineDraft?.isSaving = false; return false }
            let id = breaks.breaks.first { $0.start == startDate }?.id
            finishTimelineCreate(highlight: id, title: L("banner.breakAdded"), subtitle: when)
            return true
        }
        let services = draft.serviceIDs.compactMap { id in newAppointment.catalog.first { $0.id == id } }
        guard let client = draft.client, !services.isEmpty, services.count == draft.serviceIDs.count,
              draft.minutes >= draft.minimumMinutes else {
            timelineDraft?.isSaving = false
            return false
        }
        let lengths = TimelineDraft.lengths(services.map { BookingCalendar.durationMinutes($0.duration) }, total: draft.minutes)
        let booked = zip(services, lengths).map { service, minutes in
            BookingService(id: service.id, name: service.name, minutes: minutes,
                           price: Int(service.price.filter(\.isNumber)) ?? 0, color: service.resolvedColor)
        }
        guard await newAppointment.saveBookings(client: client, services: booked, starts: [startDate], note: "", remindClient: false) else {
            timelineDraft?.isSaving = false
            return false
        }
        newAppointment.clearPendingReveal() // The dark toast below replaces the generic banner.
        let id = bookings.bookings.first { $0.start == startDate && $0.clientName == client.name }?.id
        finishTimelineCreate(highlight: id, title: L("banner.appointmentAdded"),
                             subtitle: "\(client.name) · \(services.map(\.name).joined(separator: ", ")) · \(when)")
        return true
    }

    private func finishTimelineCreate(highlight id: UUID?, title: String, subtitle: String) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { timelineDraft = nil }
        SuccessBanner.show(title, subtitle: subtitle, dark: true, action: id.map { id in
            { self.schedule.revealCreatedAppointment(id) }
        })
    }
}

struct TimelineDraft: Equatable {
    enum Section { case time, services }

    var day: Date          // start of day; fixed while the sheet is open
    var start: Int         // minute of day
    var minutes: Int
    var client: Client?
    /// The visit's services in the order they were picked.
    var serviceIDs: [UUID] = []
    var open: Section?
    var isSaving = false

    var end: Int { start + minutes }
    /// Every service takes at least 5 minutes, so a visit can't be shorter than that per service.
    var minimumMinutes: Int { max(15, 5 * serviceIDs.count) }
    var isLongEnough: Bool { minutes >= minimumMinutes }

    /// Each service's length in a visit of `total` minutes. The services keep their own lengths and
    /// the last ones absorb a duration changed in the sheet (each keeps at least 5 minutes).
    static func lengths(_ minutes: [Int], total: Int) -> [Int] {
        var result = minutes.map { max(5, $0) }
        guard !result.isEmpty else { return result }
        var difference = total - result.reduce(0, +)
        if difference > 0 { result[result.count - 1] += difference }
        for index in result.indices.reversed() where difference < 0 {
            let cut = min(-difference, result[index] - 5)
            result[index] -= cut
            difference += cut
        }
        return result
    }
}
