import Combine
import Foundation

/// The master's days, shared by Home, Schedule and the booking sheet: which days are loaded, the closed
/// and marked days, the day's entries, the working hours, the free slots, and the saves of breaks and
/// closed days. The bookings live in BookingsStore and the breaks in BreaksStore.
@MainActor
final class ScheduleStore: ObservableObject {
    @Published private(set) var closedDays: Set<Date> = []
    /// Dates with a scheduled visit. Drawn immediately from the last saved list, then replaced.
    @Published private(set) var markedDays: Set<Date> = []
    /// A day whose request failed. Until then a missing key is still loading.
    @Published private(set) var dayLoadFailed: String?
    @Published private var loadedDayKeys: Set<String> = []
    /// The day the Schedule tab shows.
    @Published var scheduleDate = Date()
    /// A just-created timeline block glows for a moment.
    @Published var timelineHighlight: UUID?

    /// False in previews and the mock session: nothing is fetched or saved, the day changes locally.
    let isRemote: Bool
    private let repository: ScheduleRepository
    private unowned let requests: RequestCoordinator
    private let bookings: BookingsStore
    private let breaks: BreaksStore
    /// The mock session's sample appointments and breaks, which occupy today; empty with a server.
    private let previewAppointments: [TodayAppointment]
    private let previewBreaks: [ScheduleEntry]
    private let profile: () -> RegistrationDraft
    private let isOnHome: () -> Bool
    private var dayGeneration = 0
    private var activeDayKey: String?
    private var homeDayKey: String?
    private var daysToRefresh: Set<String> = []
    private var availabilityCache: [String: [Date]] = [:]
    private var bookingsChanges: AnyCancellable?
    private var breaksChanges: AnyCancellable?

    /// TODO(arch): [profile] (working hours, places) and [isOnHome] come from Session and Router once they leave AppState (module 8).
    init(repository: ScheduleRepository, requests: RequestCoordinator, isRemote: Bool, bookings: BookingsStore, breaks: BreaksStore,
         previewAppointments: [TodayAppointment] = [], previewBreaks: [ScheduleEntry] = [],
         profile: @escaping () -> RegistrationDraft, isOnHome: @escaping () -> Bool) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.bookings = bookings
        self.breaks = breaks
        self.previewAppointments = previewAppointments
        self.previewBreaks = previewBreaks
        self.profile = profile
        self.isOnHome = isOnHome
        // The day's rows are built from the bookings and the breaks, so screens that observe this store redraw with them.
        bookingsChanges = bookings.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
        breaksChanges = breaks.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: Derived

    func isDayClosed(_ date: Date) -> Bool {
        closedDays.contains(BookingCalendar.calendar.startOfDay(for: date))
    }

    private var activeMockAppointments: [TodayAppointment] {
        previewAppointments.filter { !bookings.cancelledAppointmentIDs.contains($0.id) }
    }

    var bookingHours: BookingHours {
        let draft = profile()
        return BookingHours(weekdays: draft.selectedWeekdays,
                                 start: BookingCalendar.minuteOfDay(draft.workStart),
                                 end: BookingCalendar.minuteOfDay(draft.workEnd),
                                 breakStart: BookingCalendar.minuteOfDay(draft.breakStart),
                                 breakEnd: BookingCalendar.minuteOfDay(draft.breakEnd),
                                 days: draft.dayHours.mapValues { BookingCalendar.minuteOfDay($0.start)..<BookingCalendar.minuteOfDay($0.end) }, intervals: draft.workIntervals)
    }

    /// Gaps between the day's work intervals, or the classic lunch break.
    func regularBreaks(on date: Date) -> [Range<Int>] {
        let draft = profile()
        if draft.workIntervals != nil {
            let intervals = draft.intervals(on: date)
            return zip(intervals, intervals.dropFirst()).compactMap { $0.end < $1.start ? $0.end..<$1.start : nil }
        }
        let hours = bookingHours
        return hours.breakEnd > hours.breakStart ? [hours.breakStart..<hours.breakEnd] : []
    }

    var todayAppointments: [TodayAppointment] {
        guard isRemote || !isDayClosed(Date()) else { return [] }
        // No-shows earn nothing, so they leave today's list and its totals.
        let created = bookings.activeBookings.filter { !$0.isPending && !bookings.noShowAppointmentIDs.contains($0.id) && BookingCalendar.calendar.isDateInToday($0.start) }.map { booking in
            TodayAppointment(id: booking.id, time: BookingCalendar.time(booking.start),
                             name: booking.clientName, service: booking.serviceNames,
                             duration: Strings.Common.duration(booking.minutes), price: BookingCalendar.money(booking.price),
                             additionalInfo: booking.note.isEmpty ? nil : booking.note, workplace: booking.workplace?.label, serviceColor: booking.services.first?.resolvedColor ?? ServicePalette.colors[0])
        }
        return (activeMockAppointments + created).sorted { $0.time < $1.time }
    }

    /// `includeInactive` adds cancelled and missed visits (the list shows them
    /// struck through); the timeline keeps only bookings that occupy time.
    func scheduleEntries(on date: Date, includeInactive: Bool = false) -> [ScheduleEntry] {
        guard isRemote || !isDayClosed(date) else { return [] }
        var entries: [ScheduleEntry] = []
        if BookingCalendar.calendar.isDateInToday(date) {
            entries = activeMockAppointments.map {
                ScheduleEntry(id: $0.id, time: $0.time, title: $0.name,
                              subtitle: "\($0.service) · \($0.duration)", price: $0.price,
                              isBreak: false, additionalInfo: $0.additionalInfo,
                              durationMinutes: BookingCalendar.durationMinutes($0.duration))
            } + previewBreaks
        }
        let visible = includeInactive ? bookings.bookings : bookings.activeBookings.filter { !bookings.noShowAppointmentIDs.contains($0.id) }
        entries += visible.filter { BookingCalendar.calendar.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: $0.clientName,
                          subtitle: "\($0.serviceNames) · \(Strings.Common.duration($0.minutes))", price: BookingCalendar.money($0.price),
                          fullPrice: $0.discount == nil ? nil : BookingCalendar.money($0.fullPrice),
                          isBreak: false, additionalInfo: $0.note.isEmpty ? nil : $0.note, durationMinutes: $0.minutes, workplace: $0.workplace?.label, serviceColor: $0.services.first?.resolvedColor ?? ServicePalette.colors[0],
                          status: bookings.appointmentStatus($0),
                          details: "\(BookingCalendar.time($0.start)) – \(BookingCalendar.time($0.end)) · \($0.serviceNames)")
        }
        entries += breaks.breaks.filter { BookingCalendar.calendar.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: Strings.Schedule.breakLabel,
                          subtitle: Strings.Common.duration($0.minutes), price: nil, isBreak: true, additionalInfo: nil, durationMinutes: $0.minutes,
                          details: "\(BookingCalendar.time($0.start)) – \(BookingCalendar.time($0.start.addingTimeInterval(Double($0.minutes) * 60)))")
        }
        return entries.sorted { $0.time < $1.time }
    }

    func timelineRange(on date: Date) -> Range<Int>? {
        guard isRemote else { return isDayClosed(date) ? nil : bookingHours.range(on: date) }
        var range = bookingHours.range(on: date)
        // Changing working hours must not hide appointments already saved.
        // Availability still uses bookingHours, not this display range.
        for entry in scheduleEntries(on: date) {
            let parts = entry.time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let start = parts[0] * 60 + parts[1]
            let end = start + entry.durationMinutes
            range = min(range?.lowerBound ?? start, start)..<max(range?.upperBound ?? end, end)
        }
        return range
    }

    // MARK: Free slots

    /// Local free starts; with [buffer], the break after the visit has to be free too (as on the server).
    /// The visit also avoids the mock session's sample events; its break is judged against bookings and breaks only.
    func availableStarts(on date: Date, minutes: Int, buffer: Int = 0, now: Date = Date()) -> [Date] {
        let active = bookings.activeBookings.map { DateInterval(start: $0.start, end: $0.end) } + breaks.breaks.map(\.interval)
        var visitBusy = active
        if !isRemote && BookingCalendar.calendar.isDate(date, inSameDayAs: now) {
            for appointment in activeMockAppointments {
                let components = appointment.time.split(separator: ":").compactMap { Int($0) }
                if components.count == 2,
                   let start = BookingCalendar.date(on: date, minute: components[0] * 60 + components[1]) {
                    visitBusy.append(DateInterval(start: start, duration: Double(BookingCalendar.durationMinutes(appointment.duration) * 60)))
                }
            }
            for entry in previewBreaks {
                let components = entry.time.split(separator: ":").compactMap { Int($0) }
                if components.count == 2,
                   let start = BookingCalendar.date(on: date, minute: components[0] * 60 + components[1]) {
                    visitBusy.append(DateInterval(start: start, duration: Double(BookingCalendar.durationMinutes(entry.subtitle) * 60)))
                }
            }
        }
        let draft = profile()
        return FreeSlots.starts(on: date, minutes: minutes, buffer: buffer, now: now, isClosed: isDayClosed(date),
                                hours: bookingHours, intervals: draft.workIntervals != nil ? draft.intervals(on: date) : nil,
                                visitBusy: visitBusy, bufferBusy: active)
    }

    /// Free starts of a visit of [minutes], as the server last answered; empty until it has.
    func cachedStarts(on date: Date, minutes: Int, buffer: Int = 0) -> [Date] {
        availabilityCache["\(BackendDate.day(date))|\(minutes)|\(buffer)"] ?? []
    }

    // MARK: Reads

    /// True once this day's visits have arrived. The list uses it so an empty day is not shown while the request is still open.
    func hasLoadedDay(_ date: Date) -> Bool { loadedDayKeys.contains(BackendDate.day(date)) }

    func selectHomeDay(_ date: Date) {
        activeDayKey = BackendDate.day(date)
    }

    func loadDay(_ date: Date) async {
        guard isRemote else { return }
        let key = BackendDate.day(date)
        activeDayKey = key
        dayGeneration += 1
        let generation = dayGeneration
        if !loadedDayKeys.contains(key) { dayLoadFailed = nil }
        do {
            let page = try await repository.day(key)
            applyDay(page)
        } catch is CancellationError {
            return
        } catch {
            if generation == dayGeneration {
                dayLoadFailed = key
                requests.report(error)
            }
        }
    }

    func loadClosedDays() async {
        guard isRemote else { return }
        do {
            let page = try await repository.closedDays()
            closedDays = Set(page.days.compactMap(BackendDate.parseDay))
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    func loadAvailability(on date: Date, minutes: Int, buffer: Int = 0) async {
        guard isRemote, (5...720).contains(minutes) else { return }
        do {
            let page = try await repository.availability(day: BackendDate.day(date), minutes: minutes, buffer: buffer)
            availabilityCache["\(BackendDate.day(date))|\(minutes)|\(buffer)"] = page.starts
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    // MARK: Saves

    /// Closing is reversible in the preview: keep appointments in memory,
    /// exclude them from Home/Schedule and block new bookings until reopened.
    func setDayClosed(_ date: Date, closed: Bool) {
        let day = BookingCalendar.calendar.startOfDay(for: date)
        if closed { closedDays.insert(day) } else { closedDays.remove(day) }
    }

    @discardableResult
    func addBreak(start: Date, minutes: Int) -> Bool {
        guard availableStarts(on: start, minutes: minutes).contains(start) else { return false }
        breaks.add(ScheduleBreak(start: start, minutes: minutes))
        return true
    }

    @discardableResult
    func saveBreak(start: Date, minutes: Int) async -> Bool {
        guard isRemote else { return addBreak(start: start, minutes: minutes) }
        return await requests.write {
            let id = try await repository.createBreak(start: start, minutes: minutes)
            if !breaks.contains(id: id) {
                breaks.add(ScheduleBreak(id: id, start: start, minutes: minutes))
            }
            daysToRefresh.insert(BackendDate.day(start))
            await requests.refreshAfterSave()
        }
    }

    @discardableResult
    func saveDayClosed(_ date: Date, closed: Bool) async -> Bool {
        guard isRemote else { setDayClosed(date, closed: closed); return true }
        return await requests.write {
            try await repository.setClosed(day: BackendDate.day(date), closed: closed)
            setDayClosed(date, closed: closed)
            await requests.refreshAfterSave()
        }
    }

    // MARK: Reveal

    /// Scrolls the new block into view and lets it glow; off Home the Schedule jumps to its day.
    func revealCreatedAppointment(_ id: UUID) {
        guard let booking = bookings.booking(id: id) else { return }
        if !isOnHome() { scheduleDate = booking.start }
        timelineHighlight = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.timelineHighlight == id { self?.timelineHighlight = nil }
        }
    }

    // MARK: Updates from AppState
    // TODO(arch): AppState calls these until Session leaves it (module 8).

    /// The Home response: its day replaces the day's bookings (keeping the waiting, cancelled and missed
    /// ones) and breaks, and sets whether the day is closed.
    func applyHome(day: String, events: [BackendEvent], closed: Bool) {
        homeDayKey = day
        replaceDay(day, events: events, keepHistory: true)
        setClosed(day, closed)
        remember(day)
    }

    func applyDay(_ page: DayPage) {
        replaceDay(page.day, events: page.events, keepHistory: false)
        setClosed(page.day, page.closed)
        remember(page.day)
    }

    /// A save changed this day: the next refresh reads it again.
    func markForRefresh(_ day: String) { daysToRefresh.insert(day) }

    /// Before the refresh that follows a save: days that are no longer in view must load again when opened,
    /// and the free slots are stale.
    func beginSaveRefresh() {
        let visibleDays = daysToRefresh.union([activeDayKey, homeDayKey].compactMap { $0 })
        loadedDayKeys.formIntersection(visibleDays)
        availabilityCache = [:]
    }

    /// The days a refresh reads besides Home: the open day and the ones a save changed.
    func daysToRead() -> [String] {
        Array(daysToRefresh.union([activeDayKey].compactMap { $0 }).filter { $0 != homeDayKey })
    }

    func finishSaveRefresh() { daysToRefresh = [] }

    func applyMarked(_ days: [String], master: UUID) {
        markedDays = Set(days.compactMap(BackendDate.parseDay))
        UserDefaults.standard.set(days, forKey: "markedDays." + master.uuidString)
    }

    func showCachedMarks(_ master: UUID) {
        let days = UserDefaults.standard.stringArray(forKey: "markedDays." + master.uuidString) ?? []
        markedDays = Set(days.compactMap(BackendDate.parseDay))
    }

    /// Sign-out. The cached marks are removed only while the credential is still known.
    func reset(clearingMarksOf master: UUID?) {
        closedDays = []
        if let master { UserDefaults.standard.removeObject(forKey: "markedDays." + master.uuidString) }
        markedDays = []
        loadedDayKeys = []
        activeDayKey = nil
        homeDayKey = nil
        daysToRefresh = []
        dayLoadFailed = nil
        dayGeneration += 1
        availabilityCache = [:]
        scheduleDate = Date()
    }

    private func replaceDay(_ day: String, events: [BackendEvent], keepHistory: Bool) {
        bookings.replaceDay(day, events: events, keepHistory: keepHistory)
        breaks.replaceDay(day, events: events)
    }

    private func setClosed(_ day: String, _ closed: Bool) {
        guard let date = BackendDate.parseDay(day) else { return }
        if closed { closedDays.insert(date) } else { closedDays.remove(date) }
    }

    private func remember(_ day: String) {
        guard !loadedDayKeys.contains(day) else { return }
        loadedDayKeys = loadedDayKeys.union([day])
    }
}
