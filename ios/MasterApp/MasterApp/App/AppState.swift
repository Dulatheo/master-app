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

/// The 5 paginated steps inside the single Registration screen. Order
/// matters -- it drives both the swipe order and the progress dots.
enum RegistrationStep: Int, CaseIterable {
    case aboutYou
    case myWork
    case workplace
    case myServices
    case workingHours
}

@MainActor
final class AppState: ObservableObject {
    @Published var screen: Screen = .auth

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
        registrationStep = .aboutYou
        isVerificationCodePresented = false
    }

    // MARK: - Main app

    /// Presented as a `.sheet` from `MainTabShell`, the common ancestor of
    /// every place "+ New appointment" can be tapped from (Home, Schedule,
    /// the Clients list, and a Client's own detail screen).
    @Published var isNewAppointmentPresented = false
    @Published var newAppointmentClient: Client?
    @Published var newAppointmentDate = Date()
    @Published var newAppointmentStart: Date?
    @Published var scheduleDate = Date()
    @Published var appointmentNotice: String?

    // Mock data plus newly created values, for this app session only.
    @Published private(set) var bookings: [Booking] = []
    @Published private(set) var addedClients: [Client] = []
    @Published private(set) var addedBreaks: [ScheduleBreak] = []
    @Published private(set) var closedDays: Set<Date> = []
    @Published private(set) var cancelledAppointmentIDs: Set<UUID> = []
    @Published var notificationsRead = false
    @Published var hasPendingRequest = true
    @Published var notifyBookingRequests = true
    @Published var notifyCancellations = true

    func isDayClosed(_ date: Date) -> Bool {
        closedDays.contains(Calendar.current.startOfDay(for: date))
    }

    /// Closing is reversible in the preview: keep appointments in memory,
    /// exclude them from Home/Schedule and block new bookings until reopened.
    func setDayClosed(_ date: Date, closed: Bool) {
        let day = Calendar.current.startOfDay(for: date)
        if closed { closedDays.insert(day) } else { closedDays.remove(day) }
    }

    @discardableResult
    func addBreak(start: Date, minutes: Int) -> Bool {
        guard availableStarts(on: start, minutes: minutes).contains(start) else { return false }
        addedBreaks.append(ScheduleBreak(start: start, minutes: minutes))
        return true
    }

    var clients: [Client] { addedClients + ClientMocks.all }

    private var activeBookings: [Booking] {
        bookings.filter { !cancelledAppointmentIDs.contains($0.id) }
    }

    private var activeMockAppointments: [TodayAppointment] {
        HomeMocks.todayAppointments.filter { !cancelledAppointmentIDs.contains($0.id) }
    }

    /// Cancel one occurrence, not the client or a recurring series. Keep the
    /// original mock/session data so cancellation is distinct from deletion.
    @discardableResult
    func cancelAppointment(id: UUID) -> Bool {
        guard !cancelledAppointmentIDs.contains(id),
              bookings.contains(where: { $0.id == id }) || HomeMocks.todayAppointments.contains(where: { $0.id == id })
        else { return false }
        cancelledAppointmentIDs.insert(id)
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
            segment: .new, visitCount: 0, lastVisit: Strings.AddClient.noVisits,
            totalSpent: "0 ₸", averageCheck: "—", upcomingVisit: nil,
            note: note.isEmpty ? nil : note, visitHistory: []
        )
        addedClients.insert(client, at: 0)
        return true
    }

    var bookingServices: [MockService] {
        registrationDraft.services.isEmpty ? NewAppointmentMocks.services : registrationDraft.services
    }

    func openNewAppointment(client: Client? = nil, date: Date = Date(), start: Date? = nil) {
        newAppointmentClient = client
        newAppointmentDate = max(Calendar.current.startOfDay(for: start ?? date), Calendar.current.startOfDay(for: Date()))
        newAppointmentStart = start.flatMap { Calendar.current.isDate($0, inSameDayAs: newAppointmentDate) ? $0 : nil }
        isNewAppointmentPresented = true
    }

    var todayAppointments: [TodayAppointment] {
        guard !isDayClosed(Date()) else { return [] }
        let created = activeBookings.filter { Calendar.current.isDateInToday($0.start) }.map { booking in
            TodayAppointment(id: booking.id, time: BookingCalendar.time(booking.start),
                             name: booking.clientName, service: booking.serviceNames,
                             duration: Strings.Common.minutesShort(booking.minutes), price: BookingCalendar.money(booking.price),
                             additionalInfo: booking.note.isEmpty ? nil : booking.note)
        }
        return (activeMockAppointments + created).sorted { $0.time < $1.time }
    }

    func scheduleEntries(on date: Date) -> [ScheduleEntry] {
        guard !isDayClosed(date) else { return [] }
        var entries: [ScheduleEntry] = []
        if Calendar.current.isDateInToday(date) {
            entries = activeMockAppointments.map {
                ScheduleEntry(id: $0.id, time: $0.time, title: $0.name,
                              subtitle: "\($0.service) · \($0.duration)", price: $0.price,
                              isBreak: false, additionalInfo: $0.additionalInfo,
                              durationMinutes: BookingCalendar.durationMinutes($0.duration))
            } + ScheduleMocks.todayEntries.filter(\.isBreak)
        }
        entries += activeBookings.filter { Calendar.current.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: $0.clientName,
                          subtitle: "\($0.serviceNames) · \(Strings.Common.minutesShort($0.minutes))", price: BookingCalendar.money($0.price),
                          isBreak: false, additionalInfo: $0.note.isEmpty ? nil : $0.note, durationMinutes: $0.minutes)
        }
        entries += addedBreaks.filter { Calendar.current.isDate($0.start, inSameDayAs: date) }.map {
            ScheduleEntry(id: $0.id, time: BookingCalendar.time($0.start), title: Strings.Schedule.breakLabel,
                          subtitle: Strings.Common.minutesShort($0.minutes), price: nil, isBreak: true, additionalInfo: nil, durationMinutes: $0.minutes)
        }
        return entries.sorted { $0.time < $1.time }
    }

    var bookingHours: BookingHours {
        let draft = registrationDraft
        return BookingHours(weekdays: draft.selectedWeekdays,
                                 start: BookingCalendar.minuteOfDay(draft.workStart),
                                 end: BookingCalendar.minuteOfDay(draft.workEnd),
                                 breakStart: BookingCalendar.minuteOfDay(draft.breakStart),
                                 breakEnd: BookingCalendar.minuteOfDay(draft.breakEnd))
    }

    func workingRange(on date: Date) -> Range<Int>? {
        isDayClosed(date) ? nil : bookingHours.range(on: date)
    }

    func availableStarts(on date: Date, minutes: Int, now: Date = Date()) -> [Date] {
        guard !isDayClosed(date) else { return [] }
        let hours = bookingHours
        var busy = activeBookings.map { DateInterval(start: $0.start, end: $0.end) }
        busy += addedBreaks.map(\.interval)
        if Calendar.current.isDate(date, inSameDayAs: now) {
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
        return BookingCalendar.availableStarts(on: date, minutes: minutes, hours: hours, busy: busy, now: now)
    }

    /// Validate every occurrence before adding anything, including a new client.
    func createBookings(client: Client, services: [BookingService], starts: [Date], note: String, remindClient: Bool) -> Bool {
        let minutes = services.reduce(0) { $0 + $1.minutes }
        guard !starts.isEmpty, !services.isEmpty,
              services.allSatisfy({ (5...720).contains($0.minutes) && (0...10_000_000).contains($0.price) }),
              starts.allSatisfy({ availableStarts(on: $0, minutes: minutes).contains($0) }) else { return false }
        let ordered = starts.sorted()
        for (first, second) in zip(ordered, ordered.dropFirst()) {
            guard first.addingTimeInterval(Double(minutes * 60)) <= second else { return false }
        }
        if !clients.contains(where: { $0.id == client.id }) { addedClients.insert(client, at: 0) }
        bookings += starts.map {
            Booking(clientName: client.name, clientPhone: client.phone, start: $0,
                    services: services, note: note.trimmingCharacters(in: .whitespacesAndNewlines), remindClient: remindClient)
        }
        scheduleDate = starts[0]
        appointmentNotice = Strings.NewAppointment.appointmentsCreated(starts.count)
        return true
    }

    func go(to screen: Screen) {
        self.screen = screen
    }

    /// Resets everything back to a fresh install and returns to phone
    /// entry -- lets a tester run through the whole app again without
    /// force-quitting. All mock bookings and clients also reset here.
    /// Nothing here was ever persisted, so "logging
    /// out" is just discarding this session's in-memory state.
    func logOut() {
        screen = .auth
        isVerificationCodePresented = false
        registrationStep = .aboutYou
        registrationDraft = RegistrationDraft()
        isNewAppointmentPresented = false
        bookings = []
        addedClients = []
        addedBreaks = []
        closedDays = []
        cancelledAppointmentIDs = []
        notificationsRead = false
        hasPendingRequest = true
        notifyBookingRequests = true
        notifyCancellations = true
        newAppointmentClient = nil
        scheduleDate = Date()
        appointmentNotice = nil
    }
}
