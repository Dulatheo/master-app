import Combine
import Foundation

/// The booking flow: the "New appointment" sheet's request (who, when, which services), the service
/// catalog it offers, "Repeat" for a past visit, booking creation, and the banner that follows it.
@MainActor
final class NewAppointmentStore: ObservableObject {
    /// Presented as a `.sheet` from `MainTabShell`, the common ancestor of every place
    /// "+ New appointment" can be tapped from (Home, Schedule, the Clients list, a client's card).
    @Published var isPresented = false
    @Published private(set) var client: Client?
    @Published private(set) var date = Date()
    @Published private(set) var start: Date?
    /// "Повторить" in a client's history: the visit's services at today's catalog prices.
    @Published private(set) var services: [BookingService] = []
    @Published private(set) var appointmentNotice: String?
    private(set) var createdAppointmentToReveal: UUID?

    /// False in previews and the mock session: nothing is saved on a server, the booking is kept locally.
    let isRemote: Bool
    private unowned let requests: RequestCoordinator
    private let bookings: BookingsStore
    private let clients: ClientsStore
    private let breaks: BreaksStore
    private let schedule: ScheduleStore
    private let profile: ProfileStore
    private var profileChanges: AnyCancellable?

    init(requests: RequestCoordinator, isRemote: Bool, bookings: BookingsStore, clients: ClientsStore, breaks: BreaksStore,
         schedule: ScheduleStore, profile: ProfileStore) {
        self.requests = requests
        self.isRemote = isRemote
        self.bookings = bookings
        self.clients = clients
        self.breaks = breaks
        self.schedule = schedule
        self.profile = profile
        // The service catalog and places come from the profile draft.
        profileChanges = profile.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: Sheet

    func open(client: Client? = nil, date: Date = Date(), start: Date? = nil, services: [BookingService] = []) {
        self.client = client
        self.services = services
        self.date = max(BookingCalendar.calendar.startOfDay(for: start ?? date), BookingCalendar.calendar.startOfDay(for: Date()))
        self.start = start.flatMap { BookingCalendar.calendar.isDate($0, inSameDayAs: self.date) ? $0 : nil }
        isPresented = true
    }

    /// What the sheet's dismissal shows: the banner text and the booking to reveal. Both are cleared.
    func takeNotice() -> (text: String, reveal: UUID?)? {
        let id = createdAppointmentToReveal
        createdAppointmentToReveal = nil
        guard let text = appointmentNotice else { return nil }
        appointmentNotice = nil
        return (text, id)
    }

    /// The timeline shows its own toast, which replaces the generic banner.
    func clearPendingReveal() {
        createdAppointmentToReveal = nil
        appointmentNotice = nil
    }

    // MARK: Catalog

    /// The services the master offers; the mock session falls back to samples while the profile has none.
    var catalog: [MockService] {
        let services = profile.draft.services
        return !isRemote && services.isEmpty ? NewAppointmentMocks.services : services
    }

    /// A past visit's services at the current catalog's duration and price; services no longer offered keep their own.
    func repeatServices(of booking: Booking) -> [BookingService] {
        let offered = catalog
        return booking.services.map { old in
            guard let current = offered.first(where: { $0.id == old.id }) ?? offered.first(where: { $0.name == old.name }) else { return old }
            return BookingService(id: current.id, name: current.name, minutes: max(5, BookingCalendar.durationMinutes(current.duration)),
                                  price: Int(current.price.filter(\.isNumber)) ?? old.price, color: current.resolvedColor)
        }
    }

    // MARK: Saves

    /// Validate every occurrence before adding anything, including a new client.
    func createBookings(client: Client, services: [BookingService], starts: [Date], note: String, remindClient: Bool, bufferMinutes: Int = 0,
                        discount: BookingDiscountChoice? = nil) -> Bool {
        let minutes = services.reduce(0) { $0 + $1.minutes }
        guard !starts.isEmpty, !services.isEmpty,
              services.allSatisfy({ (5...720).contains($0.minutes) && (0...10_000_000).contains($0.price) }),
              starts.allSatisfy({ schedule.availableStarts(on: $0, minutes: minutes, buffer: bufferMinutes).contains($0) }) else { return false }
        let ordered = starts.sorted()
        for (first, second) in zip(ordered, ordered.dropFirst()) {
            guard first.addingTimeInterval(Double((minutes + bufferMinutes) * 60)) <= second else { return false }
        }
        clients.insert(client)
        let created = starts.map {
            Booking(clientName: client.name, clientPhone: client.phone, start: $0,
                    services: services, note: note.trimmingCharacters(in: .whitespacesAndNewlines), remindClient: remindClient,
                    bufferMinutes: bufferMinutes, discount: discount?.booked(total: services.reduce(0) { $0 + $1.price }))
        }
        for booking in created { bookings.add(booking) }
        if bufferMinutes > 0 { breaks.addChildren(of: created, minutes: bufferMinutes) }
        createdAppointmentToReveal = created.first?.id
        schedule.scheduleDate = starts[0]
        appointmentNotice = L(starts.count > 1 ? "banner.appointmentsAdded" : "banner.appointmentAdded")
        return true
    }

    @discardableResult
    func saveBookings(client: Client, services: [BookingService], starts: [Date], note: String, remindClient: Bool, bufferMinutes: Int = 0,
                      discount: BookingDiscountChoice? = nil, reminderLead: ReminderLead? = nil) async -> Bool {
        guard isRemote else {
            return createBookings(client: client, services: services, starts: starts, note: note, remindClient: remindClient, bufferMinutes: bufferMinutes,
                                  discount: discount)
        }
        let booked = discount?.booked(total: services.reduce(0) { $0 + $1.price })
        let contact = BackendContact(client)
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        return await requests.write {
            let draft = profile.draft
            let ids = try await bookings.create(CreateBookingsRequest(expectedWorkplaces: starts.map { draft.workplace(at: $0, minutes: services.reduce(0) { $0 + $1.minutes }) }, client: contact,
                services: services.map(BackendService.init), starts: starts.map(BackendDate.string), note: note, remindClient: remindClient,
                reminderLead: remindClient ? reminderLead : nil, bufferMinutes: bufferMinutes, discount: discount?.request))
            guard ids.count == starts.count else { throw BackendError.invalidResponse }
            clients.insert(contact.client())
            for (id, start) in zip(ids, starts) {
                bookings.add(Booking(id: id, clientName: contact.name, clientPhone: contact.phone, start: start,
                    services: services, note: note, remindClient: remindClient, discount: booked))
            }
            createdAppointmentToReveal = ids.first
            if let first = starts.first { schedule.scheduleDate = first }
            appointmentNotice = L(starts.count > 1 ? "banner.appointmentsAdded" : "banner.appointmentAdded")
            for start in starts { schedule.markForRefresh(BackendDate.day(start)) }
            await requests.refreshAfterSave()
        }
    }

    /// Sign-out closes the sheet and forgets the client and the pending banner; the last date, time and services stay.
    func reset() {
        isPresented = false
        client = nil
        appointmentNotice = nil
        createdAppointmentToReveal = nil
    }
}
