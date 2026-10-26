import SwiftUI

/// Top-level destinations that own a place in `RootView`'s switch.
/// Authorization is one `.auth` module (phone entry, with verification
/// code pushed on that module's `NavigationStack`). Registration is its
/// own root screen -- not a cover on top of Auth -- so leaving it
/// replaces the current root (Home on success, Auth on back) instead of
/// sliding a modal down onto phone/code. Client Detail / New Appointment
/// are pushed/presented from inside `MainTabShell` rather than routed
/// here, so native stack/sheet presentation drives those transitions.
enum Screen: Equatable {
    case auth
    case registration
    case home
    case schedule
    case clients
    case notifications
    case more
}

/// The 4 paginated steps inside the single Registration screen. Order
/// matters -- it drives both the swipe order and the progress dots.
enum RegistrationStep: Int, CaseIterable {
    case aboutYou
    case myServices
    case workplace
    case workingHours
}

@MainActor
final class AppState: ObservableObject {
    let backend: BackendClient?
    @Published private(set) var bookingPage: BackendBookingPage?
    var bookingURL: URL? {
        guard let base = backend?.baseURL, let page = bookingPage else { return nil }
        return base.deletingLastPathComponent().appendingPathComponent("book").appendingPathComponent(page.slug)
    }
    var usesBackend: Bool { backend != nil }
    @Published private(set) var isBusy = false
    @Published private(set) var isRestoringSession: Bool
    @Published private(set) var startupError: String?
    @Published private(set) var lastError: String?
    @Published private(set) var syncWarning: String?
    @Published private(set) var authPhone = ""
    /// The master's sign-in number, shown read-only in the profile.
    @Published private(set) var masterPhone = ""
    @Published private(set) var resendAvailableAt = Date.distantPast
    private var challenge: CodeChallenge?
    private var didBootstrap = false

    init(backend: BackendClient? = nil) {
        self.backend = backend
        isRestoringSession = backend != nil
        hasPendingRequest = backend == nil
    }

    @Published var screen: Screen = .auth
    /// Set before opening More so the appointment-settings sheet appears.
    @Published var openBookingSettings = false

    // MARK: - Onboarding

    private static let introSeenKey = "onboarding.introSeen"

    /// The intro slides run once per install, before the first phone entry.
    @Published private(set) var hasSeenIntro = UserDefaults.standard.bool(forKey: AppState.introSeenKey)

    func finishIntro() {
        hasSeenIntro = true
        UserDefaults.standard.set(true, forKey: Self.introSeenKey)
    }

    /// "All set" screen between the last Registration step and the tab shell.
    @Published private(set) var isRegistrationDonePresented = false

    func leaveRegistrationDone(to screen: Screen) {
        isRegistrationDonePresented = false
        self.screen = screen
    }

    // MARK: - Authorization

    /// Drives Auth's `navigationDestination(isPresented:)` so Get Code
    /// pushes verification as a native stack screen off phone entry.
    @Published var isVerificationCodePresented = false

    func advanceAuthStep() {
        isVerificationCodePresented = true
    }

    func goBackAuthStep() {
        isVerificationCodePresented = false
    }

    // MARK: - Registration

    /// Which Registration step is currently showing. Lives here rather
    /// than as local @State in RegistrationView so it survives that view
    /// being torn down and rebuilt -- e.g. while "Add service" is
    /// presented as a sheet on top of it.
    @Published var registrationStep: RegistrationStep = .aboutYou

    /// Everything typed/picked across all 5 Registration steps. See
    /// `RegistrationDraft` -- one shared struct instead of scattered
    /// per-step @State, so no step's data is lost as the pager moves on.
    @Published var registrationDraft = RegistrationDraft()

    /// Replaces Auth at the RootView level. Registration is not presented
    /// over phone/code, and there is no way back to Auth from here.
    func beginRegistration() {
        screen = .registration
    }

    /// Called by `RegistrationView` when its primary button is pressed on
    /// the last step. There is no path back to Auth from here -- Back on
    /// later steps only pages within Registration.
    func completeRegistration() {
        screen = .home
        isRegistrationDonePresented = true
        registrationStep = .aboutYou
        isVerificationCodePresented = false
    }

    // MARK: - Main app

    /// Presented as a `.sheet` from `MainTabShell`, the common ancestor of
    /// every place "+ New appointment" can be tapped from (Home, Schedule,
    /// the Clients list, and a Client's own detail screen).
    @Published var isNewAppointmentPresented = false
    /// Quick-create sheet over the calendar timeline (see TimelineCreate.swift).
    @Published var timelineDraft: TimelineDraft?
    /// A just-created timeline block glows for a moment.
    @Published var timelineHighlight: UUID?
    /// "+" in the Schedule header (calendar mode): open the sheet on the next free hour.
    @Published var timelineQuickCreate = false
    @Published var newAppointmentClient: Client?
    @Published var newAppointmentDate = Date()
    @Published var newAppointmentStart: Date?
    /// "Повторить" in a client's history: the visit's services at today's catalog prices.
    @Published var newAppointmentServices: [BookingService] = []
    /// The open client card's totals; nil until it arrives.
    @Published private(set) var clientCard: ClientCardPage?
    @Published var scheduleDate = Date()
    @Published var appointmentNotice: String?
    var createdAppointmentToReveal: UUID?

    // Loaded server data in the app; previews use their own in-memory values.
    @Published private(set) var bookings: [Booking] = []
    @Published private(set) var addedClients: [Client] = []
    /// The master's group thresholds and the chip counts that came with the client list.
    @Published private(set) var clientGroups = ClientGroupSettings.defaults
    @Published private(set) var clientGroupCounts: ClientGroupCounts?
    @Published private(set) var addedBreaks: [ScheduleBreak] = []
    /// "Акции" and the master's today ("YYYY-MM-DD") they were sorted against.
    @Published private(set) var promotions: [Promotion] = []
    @Published private(set) var promotionsToday = BackendDate.day(Date())
    @Published private(set) var closedDays: Set<Date> = []
    @Published private(set) var cancelledAppointmentIDs: Set<UUID> = []
    /// Finished visits the client did not attend (server status `no_show`).
    @Published private(set) var noShowAppointmentIDs: Set<UUID> = []
    @Published var notificationsRead = false
    @Published var hasPendingRequest = true
    var pendingBookings: [Booking] { activeBookings.filter(\.isPending).sorted { $0.start < $1.start } }
    /// Waiting requests for Home. Loaded by `GET booking-requests`, not from the workspace snapshot.
    @Published private(set) var incomingRequests: [Booking] = []
    /// Dates with a scheduled visit. Drawn immediately from the last saved list, then replaced.
    @Published private(set) var markedDays: Set<Date> = []
    @Published private(set) var monthDone = 0
    /// A day whose request failed. Until then a missing key is still loading.
    @Published private(set) var dayLoadFailed: String?
    @Published private var loadedDayKeys: Set<String> = []
    private var dayGeneration = 0
    private var activeDayKey: String?
    private var homeDayKey: String?
    private var daysToRefresh: Set<String> = []
    private var sessionEpoch = 0
    private var readGenerations: [String: Int] = [:]
    private var clientsGeneration = 0
    private var homeExtrasTask: Task<Void, Never>?
    private var historyLoaded = false
    @Published private(set) var historyIDs: [UUID] = []
    @Published private(set) var historyCursor: String?
    @Published private(set) var historyStats = HistoryStats(done: 0, cancelled: 0, revenue: 0)
    @Published private(set) var historyLoading = false
    private var historyPeriod = "month"
    private var historyFilter = "all"
    private var historyGeneration = 0
    private var historyPath: String { "history?period=\(historyPeriod)&filter=\(historyFilter)&limit=20" }
    private(set) var clientsLoaded = false
    /// True only until the first client list arrives. A later refresh keeps the rows.
    @Published private(set) var clientsLoading = false
    private var availabilityCache: [String: [Date]] = [:]
    /// Service names this master added to the catalog; never shared with others.
    @Published private(set) var customServices: [BackendCustomService] = []
    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true

    func isDayClosed(_ date: Date) -> Bool {
        closedDays.contains(BookingCalendar.calendar.startOfDay(for: date))
    }

    /// Closing is reversible in the preview: keep appointments in memory,
    /// exclude them from Home/Schedule and block new bookings until reopened.
    func setDayClosed(_ date: Date, closed: Bool) {
        let day = BookingCalendar.calendar.startOfDay(for: date)
        if closed { closedDays.insert(day) } else { closedDays.remove(day) }
    }

    @discardableResult
    func addBreak(start: Date, minutes: Int) -> Bool {
        guard availableStarts(on: start, minutes: minutes).contains(start) else { return false }
        addedBreaks.append(ScheduleBreak(start: start, minutes: minutes))
        return true
    }

    var clients: [Client] {
        guard usesBackend else { return addedClients + ClientMocks.all }
        return addedClients.map { contact in
            let upcoming = activeBookings.filter { $0.clientPhone == contact.phone && $0.start >= Date() }.min { $0.start < $1.start }
            let upcomingText = upcoming.map { "\(BookingCalendar.display($0.start, date: .abbreviated, time: .shortened)) · \($0.serviceNames)" }
            return Client(id: contact.id, name: contact.name, phone: contact.phone, initials: contact.initials,
                segment: contact.segment, visitCount: contact.visitCount, lastVisit: contact.lastVisit,
                totalSpent: contact.totalSpent, averageCheck: contact.averageCheck, upcomingVisit: upcomingText,
                note: contact.note, visitHistory: contact.visitHistory, blocked: contact.blocked,
                firstVisitAt: contact.firstVisitAt, lastVisitAt: contact.lastVisitAt, discount: contact.discount)
        }
    }

    private var activeBookings: [Booking] {
        bookings.filter { !cancelledAppointmentIDs.contains($0.id) }
    }

    private var activeMockAppointments: [TodayAppointment] {
        usesBackend ? [] : HomeMocks.todayAppointments.filter { !cancelledAppointmentIDs.contains($0.id) }
    }

    /// Cancel one occurrence, not the client or a recurring series. Keep the
    /// original mock/session data so cancellation is distinct from deletion.
    @discardableResult
    func cancelAppointment(id: UUID) -> Bool {
        guard !cancelledAppointmentIDs.contains(id),
              bookings.contains(where: { $0.id == id }) || HomeMocks.todayAppointments.contains(where: { $0.id == id })
        else { return false }
        cancelledAppointmentIDs.insert(id)
        addedBreaks.removeAll { $0.parentID == id } // Its break frees up too.
        return true
    }

    /// Creates only a client in the mock session; no appointment is added.
    @discardableResult
    func addClient(name: String, phone: String, note: String) -> Bool {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = Client.phoneDigits(phone)
        guard !name.isEmpty, (7...15).contains(digits.count), !phone.contains(where: \.isLetter),
              !clients.contains(where: { Client.phoneDigits($0.phone) == digits }) else { return false }
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let client = Client(
            name: name, phone: phone.trimmingCharacters(in: .whitespacesAndNewlines),
            initials: name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
            segment: nil, visitCount: 0, lastVisit: Strings.AddClient.noVisits,
            totalSpent: "0 ₸", averageCheck: "—", upcomingVisit: nil,
            note: note.isEmpty ? nil : note, visitHistory: []
        )
        addedClients.insert(client, at: 0)
        return true
    }

    var bookingServices: [MockService] {
        !usesBackend && registrationDraft.services.isEmpty ? NewAppointmentMocks.services : registrationDraft.services
    }

    func openNewAppointment(client: Client? = nil, date: Date = Date(), start: Date? = nil, services: [BookingService] = []) {
        newAppointmentClient = client
        newAppointmentServices = services
        newAppointmentDate = max(BookingCalendar.calendar.startOfDay(for: start ?? date), BookingCalendar.calendar.startOfDay(for: Date()))
        newAppointmentStart = start.flatMap { BookingCalendar.calendar.isDate($0, inSameDayAs: newAppointmentDate) ? $0 : nil }
        isNewAppointmentPresented = true
    }

    var todayAppointments: [TodayAppointment] {
        guard usesBackend || !isDayClosed(Date()) else { return [] }
        // No-shows earn nothing, so they leave today's list and its totals.
        let created = activeBookings.filter { !$0.isPending && !noShowAppointmentIDs.contains($0.id) && BookingCalendar.calendar.isDateInToday($0.start) }.map { booking in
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
        guard usesBackend || !isDayClosed(date) else { return [] }
        var entries: [ScheduleEntry] = []
        if BookingCalendar.calendar.isDateInToday(date) {
            entries = activeMockAppointments.map {
                ScheduleEntry(id: $0.id, time: $0.time, title: $0.name,
                              subtitle: "\($0.service) · \($0.duration)", price: $0.price,
                              isBreak: false, additionalInfo: $0.additionalInfo,
                              durationMinutes: BookingCalendar.durationMinutes($0.duration))
            } + (usesBackend ? [] : ScheduleMocks.todayEntries.filter(\.isBreak))
        }
        let visible = includeInactive ? bookings : activeBookings.filter { !noShowAppointmentIDs.contains($0.id) }
        entries += visible.filter { BookingCalendar.calendar.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: $0.clientName,
                          subtitle: "\($0.serviceNames) · \(Strings.Common.duration($0.minutes))", price: BookingCalendar.money($0.price),
                          fullPrice: $0.discount == nil ? nil : BookingCalendar.money($0.fullPrice),
                          isBreak: false, additionalInfo: $0.note.isEmpty ? nil : $0.note, durationMinutes: $0.minutes, workplace: $0.workplace?.label, serviceColor: $0.services.first?.resolvedColor ?? ServicePalette.colors[0],
                          status: appointmentStatus($0),
                          details: "\(BookingCalendar.time($0.start)) – \(BookingCalendar.time($0.end)) · \($0.serviceNames)")
        }
        entries += addedBreaks.filter { BookingCalendar.calendar.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: Strings.Schedule.breakLabel,
                          subtitle: Strings.Common.duration($0.minutes), price: nil, isBreak: true, additionalInfo: nil, durationMinutes: $0.minutes,
                          details: "\(BookingCalendar.time($0.start)) – \(BookingCalendar.time($0.start.addingTimeInterval(Double($0.minutes) * 60)))")
        }
        return entries.sorted { $0.time < $1.time }
    }

    var bookingHours: BookingHours {
        let draft = registrationDraft
        return BookingHours(weekdays: draft.selectedWeekdays,
                                 start: BookingCalendar.minuteOfDay(draft.workStart),
                                 end: BookingCalendar.minuteOfDay(draft.workEnd),
                                 breakStart: BookingCalendar.minuteOfDay(draft.breakStart),
                                 breakEnd: BookingCalendar.minuteOfDay(draft.breakEnd),
                                 days: draft.dayHours.mapValues { BookingCalendar.minuteOfDay($0.start)..<BookingCalendar.minuteOfDay($0.end) }, intervals: draft.workIntervals)
    }

    func timelineRange(on date: Date) -> Range<Int>? {
        guard usesBackend else { return isDayClosed(date) ? nil : bookingHours.range(on: date) }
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

    /// Local free starts; with [buffer], the break after the visit has to be free too (as on the server).
    func availableStarts(on date: Date, minutes: Int, buffer: Int, now: Date = Date()) -> [Date] {
        let starts = availableStarts(on: date, minutes: minutes, now: now)
        guard buffer > 0 else { return starts }
        let busy = activeBookings.map { DateInterval(start: $0.start, end: $0.end) } + addedBreaks.map(\.interval)
        return starts.filter { start in
            let from = start.addingTimeInterval(Double(minutes * 60)), to = from.addingTimeInterval(Double(buffer * 60))
            return !busy.contains { $0.start < to && $0.end > from }
        }
    }

    func availableStarts(on date: Date, minutes: Int, now: Date = Date()) -> [Date] {
        guard !isDayClosed(date) else { return [] }
        let hours = bookingHours
        var busy = activeBookings.map { DateInterval(start: $0.start, end: $0.end) }
        busy += addedBreaks.map(\.interval)
        if !usesBackend && BookingCalendar.calendar.isDate(date, inSameDayAs: now) {
            for appointment in activeMockAppointments {
                let components = appointment.time.split(separator: ":").compactMap { Int($0) }
                if components.count == 2,
                   let start = BookingCalendar.date(on: date, minute: components[0] * 60 + components[1]) {
                    busy.append(DateInterval(start: start, duration: Double(BookingCalendar.durationMinutes(appointment.duration) * 60)))
                }
            }
            for entry in ScheduleMocks.todayEntries where entry.isBreak {
                let components = entry.time.split(separator: ":").compactMap { Int($0) }
                if components.count == 2,
                   let start = BookingCalendar.date(on: date, minute: components[0] * 60 + components[1]) {
                    busy.append(DateInterval(start: start, duration: Double(BookingCalendar.durationMinutes(entry.subtitle) * 60)))
                }
            }
        }
        if registrationDraft.workIntervals != nil {
            return registrationDraft.intervals(on: date).flatMap { interval -> [Date] in
                guard minutes > 0, interval.end - interval.start >= minutes else { return [] }
                return stride(from: interval.start, through: interval.end - minutes, by: 15).compactMap { minute in
                    guard let start=BookingCalendar.date(on: date, minute: minute), start > now else { return nil }
                    let end=start.addingTimeInterval(Double(minutes*60))
                    guard !busy.contains(where: { $0.start < end && $0.end > start }) else { return nil }
                    return start
                }
            }
        }
        return BookingCalendar.availableStarts(on: date, minutes: minutes, hours: hours, busy: busy, now: now)
    }

    /// Validate every occurrence before adding anything, including a new client.
    func createBookings(client: Client, services: [BookingService], starts: [Date], note: String, remindClient: Bool, bufferMinutes: Int = 0,
                        discount: BookingDiscountChoice? = nil) -> Bool {
        let minutes = services.reduce(0) { $0 + $1.minutes }
        guard !starts.isEmpty, !services.isEmpty,
              services.allSatisfy({ (5...720).contains($0.minutes) && (0...10_000_000).contains($0.price) }),
              starts.allSatisfy({ availableStarts(on: $0, minutes: minutes, buffer: bufferMinutes).contains($0) }) else { return false }
        let ordered = starts.sorted()
        for (first, second) in zip(ordered, ordered.dropFirst()) {
            guard first.addingTimeInterval(Double((minutes + bufferMinutes) * 60)) <= second else { return false }
        }
        if !clients.contains(where: { $0.id == client.id }) { addedClients.insert(client, at: 0) }
        let created = starts.map {
            Booking(clientName: client.name, clientPhone: client.phone, start: $0,
                    services: services, note: note.trimmingCharacters(in: .whitespacesAndNewlines), remindClient: remindClient,
                    bufferMinutes: bufferMinutes, discount: discount?.booked(total: services.reduce(0) { $0 + $1.price }))
        }
        bookings += created
        if bufferMinutes > 0 {
            addedBreaks += created.map { ScheduleBreak(start: $0.end, minutes: bufferMinutes, parentID: $0.id) }
        }
        createdAppointmentToReveal = created.first?.id
        scheduleDate = starts[0]
        appointmentNotice = L(starts.count > 1 ? "banner.appointmentsAdded" : "banner.appointmentAdded")
        return true
    }

    func revealCreatedAppointment(_ id: UUID) {
        guard let booking = bookings.first(where: { $0.id == id }) else { return }
        if screen != .home { scheduleDate = booking.start }
        timelineHighlight = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) { [weak self] in
            if self?.timelineHighlight == id { self?.timelineHighlight = nil }
        }
    }

    func go(to screen: Screen) {
        self.screen = screen
    }

    /// Clears private UI state. Live callers use signOut() to revoke the
    /// server session and remove the Keychain credential before clearing it.
    func logOut() {
        bookingPage = nil
        masterPhone = ""
        screen = .auth
        isVerificationCodePresented = false
        isRegistrationDonePresented = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        isNewAppointmentPresented = false
        openBookingSettings = false
        bookings = []
        incomingRequests = []
        addedClients = []
        addedBreaks = []
        promotions = []
        closedDays = []
        cancelledAppointmentIDs = []
        noShowAppointmentIDs = []
        customServices = []
        if let id = backend?.credential?.masterID { UserDefaults.standard.removeObject(forKey: "markedDays." + id.uuidString) }
        markedDays = []
        monthDone = 0
        loadedDayKeys = []
        activeDayKey = nil
        homeDayKey = nil
        daysToRefresh = []
        sessionEpoch += 1
        homeExtrasTask?.cancel()
        homeExtrasTask = nil
        dayLoadFailed = nil
        dayGeneration += 1
        historyLoaded = false
        historyGeneration += 1; historyIDs = []; historyCursor = nil; historyLoading = false
        clientsLoaded = false
        clientsLoading = false
        availabilityCache = [:]
        notificationsRead = false
        hasPendingRequest = !usesBackend
        notifyBookingRequests = true
        notifyCancellations = true
        newAppointmentClient = nil
        scheduleDate = Date()
        appointmentNotice = nil
        createdAppointmentToReveal = nil
    }

    // MARK: - Server-backed app (previews keep the explicit in-memory mode)

    func restoreSession() async {
        guard let backend, !isBusy, !didBootstrap else { return }
        isBusy = true
        startupError = nil
        defer { isBusy = false }
        do {
            try backend.restoreSession()
            if backend.credential != nil {
                // Installs that were already signed in before the intro existed.
                if !hasSeenIntro { finishIntro() }
                if let id = backend.credential?.masterID { showCachedMarks(id) }
                let home: HomePage = try await backend.get("home")
                applyHome(home)
                screen = home.master.profileComplete ? .home : .registration
                startHomeExtras()
            }
            didBootstrap = true
            isRestoringSession = false
        } catch let error as BackendError where error.isUnauthorized {
            do {
                try backend.clearSession()
                logOut()
                didBootstrap = true
                isRestoringSession = false
            } catch { startupError = error.localizedDescription }
        } catch { startupError = error.localizedDescription }
    }

    /// Reads never take `isBusy`: that flag disables the whole UI, and SwiftUI
    /// cancels a `.refreshable` task whose view is disabled mid-pull.
    @discardableResult
    func refreshWorkspace() async -> Bool {
        if isRestoringSession { await restoreSession(); return !isRestoringSession }
        guard let backend, backend.credential != nil else { return true }
        if let refreshTask { return await refreshTask.value }
        // Unstructured so a cancelled pull gesture does not abort the request.
        let task = Task { await self.loadWorkspace(backend) }
        refreshTask = task
        defer { refreshTask = nil }
        return await task.value
    }

    private var refreshTask: Task<Bool, Never>?
    private var pendingRequestsTask: Task<Void, Never>?
    private var pendingGeneration = 0
    private var writeCount = 0

    /// Home asks for waiting requests on their own, so opening the tab does not reload the whole snapshot.
    func loadPendingRequests() async {
        guard let backend, backend.credential != nil else { return }
        if let pendingRequestsTask { return await pendingRequestsTask.value }
        let generation = pendingGeneration
        let task = Task { await self.fetchPendingRequests(backend, generation: generation) }
        pendingRequestsTask = task
        defer { pendingRequestsTask = nil }
        await task.value
    }

    private func fetchPendingRequests(_ backend: BackendClient, generation: Int) async {
        do {
            let page: BookingRequestPage = try await readPage("booking-requests")
            guard generation == pendingGeneration else { return }
            upsertPending(page.items)
        } catch is CancellationError {
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func booking(from event: BackendEvent) -> Booking {
        Booking(id: event.id, clientName: event.clientName ?? "", clientPhone: event.clientPhone ?? "", start: event.start,
            services: event.services.map(\.bookingService), note: event.note, remindClient: event.remindClient, isPending: event.status == "pending", workplace: event.workplace,
            createdAt: event.createdAt, customerNote: event.customerNote ?? "", discount: event.discount)
    }

    private func loadWorkspace(_ backend: BackendClient) async -> Bool {
        do {
            if let id = backend.credential?.masterID { showCachedMarks(id) }
            // Each read waits out a running save and retries if one lands meanwhile.
            let home: HomePage = try await readPage("home")
            applyHome(home)
            try await refreshOpenData(backend, duringWrite: false)
            syncWarning = nil
            return true
        } catch let error as BackendError where error.isUnauthorized {
            do { try backend.clearSession() } catch { lastError = error.localizedDescription; return false }
            logOut()
            lastError = L("backend.sessionExpired")
            return false
        } catch is CancellationError {
            return false
        } catch {
            lastError = error.localizedDescription
            if backend.credential != nil { syncWarning = error.localizedDescription }
            return false
        }
    }

    @discardableResult
    func requestCode(phone: String) async -> Bool {
        guard let backend else { authPhone = phone; advanceAuthStep(); return true }
        return await perform {
            let challenge: CodeChallenge = try await backend.send("auth/request-code", method: "POST", body: ["phone": phone], authenticated: false)
            self.challenge = challenge
            self.authPhone = phone
            self.resendAvailableAt = Date().addingTimeInterval(Double(challenge.retryAfterSeconds))
            self.advanceAuthStep()
        }
    }

    @discardableResult
    func verifyCode(_ code: String) async -> Bool {
        guard let backend else { beginRegistration(); return true }
        return await perform {
            guard let challenge = self.challenge else { throw BackendError.server(401, L("backend.requestCodeAgain")) }
            let verified: VerifiedSession = try await backend.send("auth/verify", method: "POST",
                body: ["challengeId": challenge.challengeId.uuidString.lowercased(), "code": code], authenticated: false)
            try backend.accept(verified)
            self.challenge = nil
            self.isVerificationCodePresented = false
            if let profile = verified.master.profile { self.registrationDraft = profile.applying(to: RegistrationDraft()) }
            self.screen = verified.master.profileComplete ? .home : .registration
            // Authentication already succeeded. A failed first download gets its
            // own retry screen, never another attempt to consume the same code.
            do {
                let home: HomePage = try await backend.get("home")
                self.applyHome(home)
                self.startHomeExtras()
            } catch {
                self.didBootstrap = false
                self.isRestoringSession = true
                self.startupError = error.localizedDescription
            }
        }
    }

    struct PendingAddressChange: Identifiable {
        let id = UUID()
        let preview: AddressPreview
    }
    @Published var pendingAddressChange: PendingAddressChange?
    private var addressDecision: CheckedContinuation<Bool, Never>?
    private(set) var profileSaveCancelled = false
    func resolveAddressChange(_ confirmed: Bool) {
        pendingAddressChange = nil
        addressDecision?.resume(returning: confirmed)
        addressDecision = nil
    }
    @discardableResult
    func saveProfile(_ draft: RegistrationDraft) async -> Bool {
        guard let backend else { registrationDraft = draft; return true }
        guard !isBusy, addressDecision == nil else { return false }
        profileSaveCancelled = false
        do {
            isBusy = true
            let body = try BackendProfile(draft)
            let preview: AddressPreview = try await backend.send("profile/preview", method: "POST", body: body)
            isBusy = false
            if !preview.affected.isEmpty {
                let confirmed = await withCheckedContinuation { continuation in
                    addressDecision = continuation
                    // RootView disables presented UI while busy. Allow that
                    // environment to re-enable before creating the alert, or
                    // UIKit keeps its actions disabled. Reserve the decision
                    // first so another save cannot start during this pause.
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 50_000_000)
                        pendingAddressChange = PendingAddressChange(preview: preview)
                    }
                }
                if !confirmed { profileSaveCancelled = true; return false }
            }
            return await perform {
                let result: SavedProfile = try await backend.send("profile?confirmationToken=\(preview.token)", method: "PUT", body: body)
                self.registrationDraft = result.profile.applying(to: draft)
                await self.reloadAfterSave()
            }
        } catch {
            isBusy = false
            lastError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func setClientBlocked(_ client: Client, blocked: Bool) async -> Bool {
        guard let backend else { return false }
        return await perform {
            let _: EmptyResponse = try await backend.send("clients/\(client.id.uuidString)/block", method: "PUT", body: ["blocked": blocked])
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func saveClient(id: UUID, name: String, phone: String, note: String) async -> Bool {
        guard let backend else { return addClient(name: name, phone: phone, note: note) }
        let contact = BackendContact(id: id, name: name, phone: phone, note: note)
        return await perform {
            let _: CreatedID = try await backend.create("clients", body: CreateContactRequest(client: contact))
            if !self.addedClients.contains(where: { $0.id == contact.id }) { self.addedClients.insert(contact.client(), at: 0) }
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func saveBookings(client: Client, services: [BookingService], starts: [Date], note: String, remindClient: Bool, bufferMinutes: Int = 0,
                      discount: BookingDiscountChoice? = nil) async -> Bool {
        guard let backend else {
            return createBookings(client: client, services: services, starts: starts, note: note, remindClient: remindClient, bufferMinutes: bufferMinutes,
                                  discount: discount)
        }
        let booked = discount?.booked(total: services.reduce(0) { $0 + $1.price })
        let contact = BackendContact(client)
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return await perform {
            let result: CreatedBookings = try await backend.create("bookings", body: CreateBookingsRequest(expectedWorkplaces: starts.map { self.registrationDraft.workplace(at: $0, minutes: services.reduce(0) { $0 + $1.minutes }) }, client: contact,
                services: services.map(BackendService.init), starts: starts.map(BackendDate.string), note: note, remindClient: remindClient,
                bufferMinutes: bufferMinutes, discount: discount?.request))
            guard result.ids.count == starts.count else { throw BackendError.invalidResponse }
            if !self.addedClients.contains(where: { $0.id == contact.id }) { self.addedClients.insert(contact.client(), at: 0) }
            for (id, start) in zip(result.ids, starts) where !self.bookings.contains(where: { $0.id == id }) {
                self.bookings.append(Booking(id: id, clientName: contact.name, clientPhone: contact.phone, start: start,
                    services: services, note: note, remindClient: remindClient, discount: booked))
            }
            self.createdAppointmentToReveal = result.ids.first
            if let first = starts.first { self.scheduleDate = first }
            self.appointmentNotice = L(starts.count > 1 ? "banner.appointmentsAdded" : "banner.appointmentAdded")
            for start in starts { self.daysToRefresh.insert(BackendDate.day(start)) }
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func saveBreak(start: Date, minutes: Int) async -> Bool {
        guard let backend else { return addBreak(start: start, minutes: minutes) }
        return await perform {
            let result: CreatedID = try await backend.create("breaks", body: CreateBreakRequest(start: BackendDate.string(start), minutes: minutes))
            if !self.addedBreaks.contains(where: { $0.id == result.id }) {
                self.addedBreaks.append(ScheduleBreak(id: result.id, start: start, minutes: minutes))
            }
            self.daysToRefresh.insert(BackendDate.day(start))
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func saveDayClosed(_ date: Date, closed: Bool) async -> Bool {
        guard let backend else { setDayClosed(date, closed: closed); return true }
        return await perform {
            let _: EmptyResponse = try await backend.send("closed-days/\(BackendDate.day(date))", method: "PUT", body: ["closed": closed])
            self.setDayClosed(date, closed: closed)
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func cancelSavedAppointment(id: UUID, banner: String = L("banner.appointmentCancelled")) async -> Bool {
        let cancelled: Bool
        if let backend {
            cancelled = await perform {
                let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/cancel", method: "PUT", body: [String: String]())
                self.cancelledAppointmentIDs.insert(id)
                self.pendingGeneration += 1
                self.incomingRequests.removeAll { $0.id == id }
                self.hasPendingRequest = !self.pendingBookings.isEmpty
                await self.reloadAfterSave()
            }
        } else {
            cancelled = cancelAppointment(id: id)
        }
        if cancelled { SuccessBanner.show(banner) }
        return cancelled
    }

    /// Marks a finished visit as a no-show, or restores it as completed.
    @discardableResult
    func setNoShow(id: UUID, _ noShow: Bool) async -> Bool {
        guard let backend else {
            if noShow { noShowAppointmentIDs.insert(id) } else { noShowAppointmentIDs.remove(id) }
            return true
        }
        return await perform {
            let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/attendance", method: "PUT", body: ["noShow": noShow])
            if noShow { self.noShowAppointmentIDs.insert(id) } else { self.noShowAppointmentIDs.remove(id) }
            await self.reloadAfterSave()
        }
    }

    /// Saves the master's note on one visit; an empty note removes it.
    @discardableResult
    func saveBookingNote(id: UUID, note: String) async -> Bool {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let backend else { setBookingNote(id, note); return true }
        return await perform {
            let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/note", method: "PUT", body: ["note": note])
            self.setBookingNote(id, note)
        }
    }

    private func setBookingNote(_ id: UUID, _ note: String) {
        if let index = bookings.firstIndex(where: { $0.id == id }) { bookings[index].note = note }
    }

    /// Local twin of the server's restore: the visit must not have started, and its time plus
    /// the break after it must still be free; then both come back.
    private func restoreLocally(_ id: UUID) -> Bool {
        guard cancelledAppointmentIDs.contains(id) else { return true }
        guard let booking = booking(id: id), booking.start > Date() else { return false }
        let until = booking.end.addingTimeInterval(Double(booking.bufferMinutes * 60))
        let busy = activeBookings.filter { $0.id != id }.map { DateInterval(start: $0.start, end: $0.end) }
            + addedBreaks.filter { $0.parentID != id }.map(\.interval)
        guard !busy.contains(where: { $0.start < until && $0.end > booking.start }) else {
            lastError = Strings.NewAppointment.timeUnavailableMessage
            return false
        }
        cancelledAppointmentIDs.remove(id)
        if booking.bufferMinutes > 0, !addedBreaks.contains(where: { $0.parentID == id }) {
            addedBreaks.append(ScheduleBreak(start: booking.end, minutes: booking.bufferMinutes, parentID: id))
        }
        return true
    }

    /// Brings back a cancelled booking that has not started, if its time is still free.
    @discardableResult
    func restoreAppointment(id: UUID) async -> Bool {
        guard let backend else { return restoreLocally(id) }
        return await perform {
            let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/restore", method: "PUT", body: [String: String]())
            self.cancelledAppointmentIDs.remove(id)
            await self.reloadAfterSave()
        }
    }

    @discardableResult
    func setBookingPageEnabled(_ enabled: Bool) async -> Bool {
        guard let backend else { return false }
        return await perform {
            self.bookingPage = try await backend.send("booking-page", method: "PUT", body: ["enabled": enabled])
        }
    }

    @discardableResult
    func setAutoConfirmBookings(_ enabled: Bool) async -> Bool {
        guard let backend else { return false }
        return await perform {
            self.bookingPage = try await backend.send("booking-page", method: "PUT", body: ["autoConfirm": enabled])
        }
    }

    @discardableResult
    func setClientsOnlyBookings(_ enabled: Bool) async -> Bool {
        guard let backend else { return false }
        return await perform {
            self.bookingPage = try await backend.send("booking-page", method: "PUT", body: ["clientsOnly": enabled])
        }
    }

    @discardableResult
    func confirmBookingRequest(id: UUID) async -> Bool {
        guard let backend else { return false }
        return await perform {
            let _: EmptyResponse = try await backend.send("bookings/\(id.uuidString)/confirm", method: "PUT", body: [String: String]())
            if let index = self.bookings.firstIndex(where: { $0.id == id }) { self.bookings[index].isPending = false }
            self.pendingGeneration += 1
            self.incomingRequests.removeAll { $0.id == id }
            self.hasPendingRequest = !self.pendingBookings.isEmpty
            SuccessBanner.show(L("banner.requestConfirmed"))
            await self.reloadAfterSave()
        }
    }

    /// Returns the saved entry; adding a name that already exists returns that entry.
    func addCustomService(named name: String) async -> BackendCustomService? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        guard let backend else {
            if let existing = customServices.first(where: { $0.name.lowercased() == name.lowercased() }) { return existing }
            let created = BackendCustomService(id: UUID(), name: name)
            customServices.append(created)
            return created
        }
        var created: BackendCustomService?
        _ = await perform {
            let result: BackendCustomService = try await backend.create("custom-services", body: ["name": name])
            if !self.customServices.contains(where: { $0.id == result.id }) { self.customServices.append(result) }
            created = result
        }
        return created
    }

    @discardableResult
    func deleteCustomService(_ service: BackendCustomService) async -> Bool {
        guard let backend else { customServices.removeAll { $0.id == service.id }; return true }
        return await perform {
            do { try await backend.delete("custom-services/\(service.id.uuidString.lowercased())") }
            catch BackendError.server(404, _) { /* Already removed on another device. */ }
            self.customServices.removeAll { $0.id == service.id }
        }
    }

    /// Settings edit an isolated copy of the state; custom services are saved
    /// immediately, so the copy hands its list back when it closes.
    func adoptCustomServices(from other: AppState) {
        customServices = other.customServices
        masterPhone = other.masterPhone // Read-only phone row in the profile editor.
    }

    @discardableResult
    func signOut() async -> Bool {
        guard let backend else { logOut(); return true }
        return await perform {
            if backend.credential != nil {
                do { try await backend.delete("auth/session") }
                catch let error as BackendError where error.isUnauthorized { /* Already revoked. */ }
            }
            try backend.clearSession()
            self.logOut()
            self.authPhone = ""
            self.challenge = nil
            self.syncWarning = nil
            self.resendAvailableAt = .distantPast
            self.isRestoringSession = false
            self.startupError = nil
        }
    }

    private func perform(_ work: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        writeCount += 1
        defer { writeCount += 1 }
        lastError = nil
        do {
            try await work()
            isBusy = false
            return true
        } catch let error as BackendError where error.isUnauthorized && backend?.credential != nil {
            do { try backend?.clearSession(); logOut(); lastError = L("backend.sessionExpired") }
            catch { lastError = error.localizedDescription }
        } catch { lastError = error.localizedDescription }
        isBusy = false
        // RootView disables the whole UI (sheets included) while busy. Callers show
        // an error alert right after this returns; an alert built in the same update
        // as `isBusy = false` keeps its buttons disabled forever. Let the screen
        // re-enable first.
        try? await Task.sleep(nanoseconds: 50_000_000)
        return false
    }

    private func reloadAfterSave() async {
        guard let backend else { return }
        do {
            let home: HomePage = try await backend.get("home")
            applyHome(home)
            let visibleDays = daysToRefresh.union([activeDayKey, homeDayKey].compactMap { $0 })
            loadedDayKeys.formIntersection(visibleDays)
            availabilityCache = [:]
            try await refreshOpenData(backend, duringWrite: true)
            daysToRefresh = []
            syncWarning = nil
        } catch { syncWarning = L("backend.savedRefreshFailed") }
    }

    /// Secondary startup resources never hold the first screen behind the splash.
    private func startHomeExtras() {
        homeExtrasTask?.cancel()
        homeExtrasTask = Task {
            async let marks: Void = loadMarkedDays()
            async let requests: Void = loadPendingRequests()
            _ = await (marks, requests)
        }
    }

    /// Calendar dots only: on failure the cached dots stay and two quiet retries
    /// follow; the "saved but not refreshed" bar is not for this.
    private func loadMarkedDays() async {
        for attempt in 0..<3 {
            do {
                if attempt > 0 { try await Task.sleep(nanoseconds: UInt64(attempt) * 3_000_000_000) }
                let page: MarkedDaysPage = try await readPage("marked-days")
                if let id = backend?.credential?.masterID { storeMarked(page.days, master: id) }
                return
            } catch is CancellationError {
                return
            } catch {
                continue
            }
        }
    }

    /// Refresh only the selected/changed dates, never every date visited this session.
    /// Inside a save (`duringWrite`) every read belongs to that save. A pull to
    /// refresh reads like any screen: it waits for a save and retries after one.
    private func refreshOpenData(_ backend: BackendClient, duringWrite: Bool) async throws {
        let writesBefore = writeCount
        func check() throws { if duringWrite && writeCount != writesBefore { throw CancellationError() } }
        let marks: MarkedDaysPage = try await readPage("marked-days", duringWrite: duringWrite)
        try check()
        let page: BookingPageView = try await readPage("booking-page", duringWrite: duringWrite)
        try check()
        let generation = pendingGeneration
        let requests: BookingRequestPage = try await readPage("booking-requests", duringWrite: duringWrite)
        try check()
        if let id = backend.credential?.masterID { storeMarked(marks.days, master: id) }
        bookingPage = page.bookingPage
        monthDone = page.monthDone
        if generation == pendingGeneration { upsertPending(requests.items) }
        let days = daysToRefresh.union([activeDayKey].compactMap { $0 })
        for day in days where day != homeDayKey {
            let one: DayPage = try await readPage("days/\(day)", duringWrite: duringWrite)
            try check()
            applyDay(one)
        }
        if clientsLoaded {
            let list: ClientListPage = try await readPage("clients", duringWrite: duringWrite)
            try check()
            applyClients(list)
        }
        if historyLoaded {
            historyGeneration += 1
            let past: HistoryPage = try await readPage(historyPath, duringWrite: duringWrite)
            try check()
            mergeHistory(past)
        }
    }

    /// A late read must not roll back a write, a newer read, or a different session.
    private func readPage<T: Decodable>(_ path: String, duringWrite: Bool = false) async throws -> T {
        guard let backend, let master = backend.credential?.masterID else { throw CancellationError() }
        let epoch = sessionEpoch
        while isBusy && !duringWrite && epoch == sessionEpoch { try await Task.sleep(nanoseconds: 25_000_000) }
        guard epoch == sessionEpoch, backend.credential?.masterID == master else { throw CancellationError() }
        let generation = (readGenerations[path] ?? 0) + 1
        readGenerations[path] = generation
        func current() -> Bool {
            sessionEpoch == epoch && backend.credential?.masterID == master && readGenerations[path] == generation
        }
        while current() {
            try Task.checkCancellation()
            while isBusy && !duringWrite && current() { try await Task.sleep(nanoseconds: 25_000_000) }
            guard current() else { break }
            let revision = writeCount
            do {
                let value: T = try await backend.get(path)
                try Task.checkCancellation()
                guard current() else { break }
                if revision == writeCount && (duringWrite || !isBusy) { return value }
            } catch is CancellationError { throw CancellationError() }
            catch {
                guard current() else { break }
                if revision == writeCount && (duringWrite || !isBusy) { throw error }
            }
            if duringWrite { break }
        }
        throw CancellationError()
    }

    /// True once this day's visits have arrived. The list uses it so an empty day is not shown while the request is still open.
    func hasLoadedDay(_ date: Date) -> Bool { loadedDayKeys.contains(BackendDate.day(date)) }

    private func remember(_ day: String) {
        guard !loadedDayKeys.contains(day) else { return }
        loadedDayKeys = loadedDayKeys.union([day])
    }

    func selectHomeDay(_ date: Date) {
        activeDayKey = BackendDate.day(date)
    }

    func loadDay(_ date: Date) async {
        guard usesBackend else { return }
        let key = BackendDate.day(date)
        activeDayKey = key
        dayGeneration += 1
        let generation = dayGeneration
        if !loadedDayKeys.contains(key) { dayLoadFailed = nil }
        do {
            let page: DayPage = try await readPage("days/\(key)")
            applyDay(page)
        } catch is CancellationError {
            return
        } catch {
            if generation == dayGeneration {
                dayLoadFailed = key
                lastError = error.localizedDescription
            }
        }
    }

    func loadClients() async {
        guard usesBackend else { return }
        clientsGeneration += 1
        let generation = clientsGeneration
        if !clientsLoaded { clientsLoading = true }
        defer { if generation == clientsGeneration { clientsLoading = false } }
        do {
            let page: ClientListPage = try await readPage("clients")
            applyClients(page)
            clientsLoaded = true
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    private func applyClients(_ page: ClientListPage) {
        addedClients = page.items.map { $0.client() }
        if let groups = page.groups { clientGroups = groups }
        clientGroupCounts = page.counts
    }

    /// Thresholds plus counts; a draft previews the counts without saving.
    func loadClientGroups(preview draft: ClientGroupSettings? = nil) async throws -> ClientGroupsPage {
        let query = draft.map { "?newDays=\($0.newDays)&regularVisits=\($0.regularVisits)&regularDays=\($0.regularDays)&lapsedDays=\($0.lapsedDays)" } ?? ""
        let page: ClientGroupsPage = try await readPage("client-groups" + query)
        if draft == nil { clientGroups = page.settings }
        return page
    }

    /// Saves the thresholds; the client list is re-read so its groups follow.
    func saveClientGroups(_ settings: ClientGroupSettings) async -> Bool {
        guard let backend else { clientGroups = settings; return true }
        return await perform {
            let page: ClientGroupsPage = try await backend.send("client-groups", method: "PUT", body: settings)
            self.clientGroups = page.settings
            if self.clientsLoaded {
                let list: ClientListPage = try await backend.get("clients")
                self.applyClients(list)
            }
        }
    }

    /// The client card: contact, group, totals and the next visit.
    func loadClientCard(_ id: UUID) async {
        guard usesBackend else { return }
        if clientCard?.client.id != id { clientCard = nil }
        do {
            let page: ClientCardPage = try await readPage("clients/\(id.uuidString)")
            clientCard = page
            let updated = page.client.client()
            if let index = addedClients.firstIndex(where: { $0.id == id }) { addedClients[index] = updated }
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    /// "Акции": all promotions and the master's today, for sorting and for the booking form.
    func loadPromotions() async {
        guard usesBackend else { return }
        do {
            let page: PromotionsPage = try await readPage("promotions")
            promotions = page.items
            promotionsToday = page.today
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    /// Promotions a visit on [date] can use, oldest first (the server's tie order).
    func promotions(on date: Date) -> [Promotion] {
        let day = BackendDate.day(date)
        return promotions.filter { $0.covers(day) }.sorted { ($0.startsOn, $0.id.uuidString) < ($1.startsOn, $1.id.uuidString) }
    }

    var activePromotionCount: Int { promotions.filter { $0.status(today: promotionsToday) == .active }.count }

    /// Creates ([id] nil) or edits a promotion; existing bookings keep their discount.
    func savePromotion(id: UUID?, _ input: PromotionInput) async -> Bool {
        guard let backend else {
            let saved = Promotion(id: id ?? UUID(), name: input.name, kind: input.kind, value: input.value, startsOn: input.startsOn, endsOn: input.endsOn, stopped: false)
            promotions.removeAll { $0.id == saved.id }; promotions.append(saved); return true
        }
        return await perform {
            let saved: Promotion = id == nil ? try await backend.send("promotions", method: "POST", body: input)
                : try await backend.send("promotions/\(id!.uuidString)", method: "PUT", body: input)
            self.promotions.removeAll { $0.id == saved.id }
            self.promotions.append(saved)
        }
    }

    func stopPromotion(_ id: UUID) async -> Bool {
        guard let backend else {
            if let index = promotions.firstIndex(where: { $0.id == id }) { promotions[index].stopped = true }
            return true
        }
        return await perform {
            let saved: Promotion = try await backend.send("promotions/\(id.uuidString)/stop", method: "PUT", body: [String: String]())
            if let index = self.promotions.firstIndex(where: { $0.id == id }) { self.promotions[index] = saved }
        }
    }

    func deletePromotion(_ id: UUID) async -> Bool {
        guard let backend else { promotions.removeAll { $0.id == id }; return true }
        return await perform {
            try await backend.delete("promotions/\(id.uuidString)")
            self.promotions.removeAll { $0.id == id }
        }
    }

    /// Sets or removes ([discount] nil) the client's "Персональная скидка"; existing bookings keep theirs.
    func saveClientDiscount(_ client: Client, _ discount: ClientDiscount?) async -> Bool {
        guard let backend else { setClientDiscount(client.id, discount); return true }
        return await perform {
            if let discount {
                let _: EmptyResponse = try await backend.send("clients/\(client.id.uuidString)/discount", method: "PUT",
                    body: ClientDiscount(kind: discount.kind, value: discount.value, note: discount.note ?? ""))
            } else {
                let _: EmptyResponse = try await backend.send("clients/\(client.id.uuidString)/discount", method: "DELETE", body: [String: String]())
            }
            self.setClientDiscount(client.id, discount)
        }
    }

    private func setClientDiscount(_ id: UUID, _ discount: ClientDiscount?) {
        if let index = addedClients.firstIndex(where: { $0.id == id }) { addedClients[index].discount = discount }
        if clientCard?.client.id == id { clientCard?.client.discount = discount }
    }

    /// Saves a client's name, phone and note, then re-reads the card and the list.
    func updateClient(_ client: Client, name: String, phone: String, note: String) async -> Bool {
        guard let backend else { return false }
        return await perform {
            let _: EmptyResponse = try await backend.send("clients/\(client.id.uuidString)", method: "PUT", body: ClientUpdate(name: name, phone: phone, note: note))
            let card: ClientCardPage = try await backend.get("clients/\(client.id.uuidString)")
            self.clientCard = card
            if let index = self.addedClients.firstIndex(where: { $0.id == client.id }) { self.addedClients[index] = card.client.client() }
        }
    }

    /// A past visit's services at the current catalog's duration and price; services no longer offered keep their own.
    func repeatServices(of booking: Booking) -> [BookingService] {
        booking.services.map { old in
            guard let current = bookingServices.first(where: { $0.id == old.id }) ?? bookingServices.first(where: { $0.name == old.name }) else { return old }
            return BookingService(id: current.id, name: current.name, minutes: max(5, BookingCalendar.durationMinutes(current.duration)),
                                  price: Int(current.price.filter(\.isNumber)) ?? old.price, color: current.resolvedColor)
        }
    }

    func loadClientVisits(_ id: UUID) async {
        guard usesBackend else { return }
        do {
            let page: EventListPage = try await readPage("clients/\(id.uuidString)/visits")
            let phones = Set(page.items.compactMap(\.clientPhone))
            if !phones.isEmpty { bookings.removeAll { phones.contains($0.clientPhone) } }
            for event in page.items { upsertBooking(event) }
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    func loadHistory(period: String? = nil, filter: String? = nil, more: Bool = false) async {
        guard usesBackend else { return }
        if more && (historyLoading || historyCursor == nil) { return }
        let nextPeriod = period ?? historyPeriod
        let nextFilter = filter ?? historyFilter
        if nextPeriod != historyPeriod || nextFilter != historyFilter { historyIDs = []; historyCursor = nil }
        historyPeriod = nextPeriod; historyFilter = nextFilter
        historyGeneration += 1
        let generation = historyGeneration
        let path = historyPath + (more ? "&cursor=\(historyCursor ?? "")" : "")
        historyLoading = true
        defer { if generation == historyGeneration { historyLoading = false } }
        do {
            let page: HistoryPage = try await readPage(path)
            guard generation == historyGeneration else { return }
            mergeHistory(page, more: more)
            historyLoaded = true
        } catch is CancellationError {
        } catch { if generation == historyGeneration { lastError = error.localizedDescription } }
    }

    func loadBookingPage() async {
        guard usesBackend else { return }
        do {
            let page: BookingPageView = try await readPage("booking-page")
            bookingPage = page.bookingPage
            monthDone = page.monthDone
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    func loadCustomServices() async {
        guard usesBackend else { return }
        do {
            let page: CustomServicePage = try await readPage("custom-services")
            customServices = page.items
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    func loadClosedDays() async {
        guard usesBackend else { return }
        do {
            let page: ClosedDaysPage = try await readPage("closed-days")
            closedDays = Set(page.days.compactMap(BackendDate.parseDay))
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    /// Free starts for a visit of [minutes]; with [buffer], the break after it has to be free too.
    func cachedStarts(on date: Date, minutes: Int, buffer: Int = 0) -> [Date] {
        availabilityCache["\(BackendDate.day(date))|\(minutes)|\(buffer)"] ?? []
    }

    func loadAvailability(on date: Date, minutes: Int, buffer: Int = 0) async {
        guard usesBackend, (5...720).contains(minutes) else { return }
        do {
            let page: AvailabilityPage = try await readPage("availability?day=\(BackendDate.day(date))&minutes=\(minutes)&buffer=\(buffer)")
            availabilityCache["\(BackendDate.day(date))|\(minutes)|\(buffer)"] = page.starts
        } catch is CancellationError {
        } catch { lastError = error.localizedDescription }
    }

    private func applyHome(_ page: HomePage) {
        homeDayKey = page.day
        masterPhone = page.master.phone
        if let profile = page.master.profile { registrationDraft = profile.applying(to: registrationDraft) }
        replaceDay(page.day, events: page.events, keepHistory: true)
        if let date = BackendDate.parseDay(page.day) {
            if page.closed { closedDays.insert(date) } else { closedDays.remove(date) }
        }
        remember(page.day)
    }

    private func applyDay(_ page: DayPage) {
        replaceDay(page.day, events: page.events, keepHistory: false)
        if let date = BackendDate.parseDay(page.day) {
            if page.closed { closedDays.insert(date) } else { closedDays.remove(date) }
        }
        remember(page.day)
    }

    /// Home keeps cancelled and no-show rows. A day request replaces everything still on the calendar.
    private func replaceDay(_ day: String, events: [BackendEvent], keepHistory: Bool) {
        bookings.removeAll { booking in
            BackendDate.day(booking.start) == day && (keepHistory
                ? !booking.isPending && !cancelledAppointmentIDs.contains(booking.id) && !noShowAppointmentIDs.contains(booking.id)
                : !cancelledAppointmentIDs.contains(booking.id) && !noShowAppointmentIDs.contains(booking.id))
        }
        addedBreaks.removeAll { BackendDate.day($0.start) == day }
        for event in events {
            if event.kind == "break" {
                addedBreaks.append(ScheduleBreak(id: event.id, start: event.start, minutes: Int(event.end.timeIntervalSince(event.start) / 60)))
            } else if event.kind == "booking" {
                upsertBooking(event)
            }
        }
    }

    private func upsertBooking(_ event: BackendEvent) {
        let next = booking(from: event)
        if let index = bookings.firstIndex(where: { $0.id == event.id }) { bookings[index] = next }
        else { bookings.append(next) }
        if event.status == "cancelled" { cancelledAppointmentIDs.insert(event.id) } else { cancelledAppointmentIDs.remove(event.id) }
        if event.status == "no_show" { noShowAppointmentIDs.insert(event.id) } else { noShowAppointmentIDs.remove(event.id) }
    }

    private func upsertPending(_ items: [BackendEvent]) {
        let ids = Set(items.map(\.id))
        bookings.removeAll { $0.isPending && !ids.contains($0.id) }
        for event in items { upsertBooking(event) }
        incomingRequests = items.filter { $0.kind == "booking" && $0.status == "pending" }.map { booking(from: $0) }.sorted { $0.start < $1.start }
        hasPendingRequest = !incomingRequests.isEmpty
    }

    private func mergeHistory(_ page: HistoryPage, more: Bool = false) {
        let ids = page.items.map(\.id)
        historyIDs = more ? historyIDs + ids.filter { !historyIDs.contains($0) } : ids
        historyCursor = page.nextCursor
        historyStats = page.stats
        historyLoading = false
        for event in page.items { upsertBooking(event) }
        monthDone = page.monthDone
    }

    private func storeMarked(_ days: [String], master: UUID) {
        markedDays = Set(days.compactMap(BackendDate.parseDay))
        UserDefaults.standard.set(days, forKey: "markedDays." + master.uuidString)
    }

    private func showCachedMarks(_ master: UUID) {
        let days = UserDefaults.standard.stringArray(forKey: "markedDays." + master.uuidString) ?? []
        markedDays = Set(days.compactMap(BackendDate.parseDay))
    }

    private func apply(_ workspace: BackendWorkspace) {
        masterPhone = workspace.master.phone
        bookingPage = workspace.bookingPage
        if let profile = workspace.master.profile { registrationDraft = profile.applying(to: registrationDraft) }
        addedClients = workspace.clients.map { $0.client() }
        bookings = workspace.events.filter { $0.kind == "booking" }.map { booking(from: $0) }
        addedBreaks = workspace.events.filter { $0.kind == "break" && $0.status == "scheduled" }.map {
            ScheduleBreak(id: $0.id, start: $0.start, minutes: Int($0.end.timeIntervalSince($0.start) / 60))
        }
        cancelledAppointmentIDs = Set(workspace.events.filter { $0.status == "cancelled" }.map(\.id))
        noShowAppointmentIDs = Set(workspace.events.filter { $0.status == "no_show" }.map(\.id))
        closedDays = Set(workspace.closedDays.compactMap(BackendDate.parseDay))
        customServices = workspace.customServices ?? []
        hasPendingRequest = !pendingBookings.isEmpty
    }
}
