import Foundation

/// The master's bookings, shared by Home, Schedule, Clients, History and Notifications: the list,
/// which of them are cancelled or missed, the month's finished-visit count, and the saves on one booking.
/// Cancelling and restoring a booking frees and takes back its break in BreaksStore.
@MainActor
final class BookingsStore: ObservableObject {
    @Published private(set) var bookings: [Booking] = []
    @Published private(set) var cancelledAppointmentIDs: Set<UUID> = []
    /// Finished visits the client did not attend (server status `no_show`).
    @Published private(set) var noShowAppointmentIDs: Set<UUID> = []
    @Published private(set) var monthDone = 0

    /// False in previews and the mock session: nothing is fetched or saved, the list changes locally.
    let isRemote: Bool
    private let repository: BookingsRepository
    private unowned let requests: RequestCoordinator
    /// The mock session's sample appointments, which cancellation accepts although they are not bookings.
    private let previewIDs: Set<UUID>
    private let breaks: BreaksStore
    private let onCancelled: (UUID) -> Void

    /// [breaks] holds the break that follows a booking: cancelling frees it, restoring takes it back.
    /// [onCancelled] tells the requests store a booking was cancelled; `AppDependencies` wires it.
    init(repository: BookingsRepository, requests: RequestCoordinator, isRemote: Bool, previewIDs: Set<UUID> = [],
         breaks: BreaksStore, onCancelled: @escaping (UUID) -> Void) {
        self.repository = repository
        self.requests = requests
        self.isRemote = isRemote
        self.previewIDs = previewIDs
        self.breaks = breaks
        self.onCancelled = onCancelled
    }

    // MARK: Derived

    var activeBookings: [Booking] {
        bookings.filter { !cancelledAppointmentIDs.contains($0.id) }
    }

    var pendingBookings: [Booking] { activeBookings.filter(\.isPending).sorted { $0.start < $1.start } }

    func booking(id: UUID) -> Booking? { bookings.first { $0.id == id } }

    func appointmentStatus(_ booking: Booking, now: Date = Date()) -> AppointmentStatus {
        if cancelledAppointmentIDs.contains(booking.id) { return .cancelled }
        if noShowAppointmentIDs.contains(booking.id) { return .noShow }
        if booking.isPending { return .pending }
        return booking.end <= now ? .done : .upcoming
    }

    /// "В прошлый раз": the client's latest completed visit before this one that has a note.
    func lastNotedVisit(before booking: Booking) -> Booking? {
        let digits = Client.phoneDigits(booking.clientPhone)
        return bookings
            .filter { $0.id != booking.id && $0.start < booking.start && Client.phoneDigits($0.clientPhone) == digits }
            .filter { appointmentStatus($0) == .done && !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .max { $0.start < $1.start }
    }

    // MARK: Reads

    func loadClientVisits(_ id: UUID) async {
        guard isRemote else { return }
        do {
            let items = try await repository.clientVisits(id)
            let phones = Set(items.compactMap(\.clientPhone))
            if !phones.isEmpty { bookings.removeAll { phones.contains($0.clientPhone) } }
            for event in items { upsert(event) }
        } catch is CancellationError {
        } catch { requests.report(error) }
    }

    // MARK: Saves

    /// Creates the bookings on the server and returns their ids in the order of the request's starts.
    /// The caller runs it inside `RequestCoordinator.write` and adds the bookings with `add`.
    func create(_ request: CreateBookingsRequest) async throws -> [UUID] {
        try await repository.create(request)
    }

    /// A booking created in this session joins the list.
    func add(_ booking: Booking) {
        if !bookings.contains(where: { $0.id == booking.id }) { bookings.append(booking) }
    }

    /// Cancel one occurrence, not the client or a recurring series. Keeps the booking in the list
    /// so cancellation is distinct from deletion.
    @discardableResult
    func cancelAppointment(id: UUID) -> Bool {
        guard !cancelledAppointmentIDs.contains(id),
              bookings.contains(where: { $0.id == id }) || previewIDs.contains(id)
        else { return false }
        cancelledAppointmentIDs.insert(id)
        breaks.removeChildren(of: id) // Its break frees up too.
        return true
    }

    @discardableResult
    func cancelSavedAppointment(id: UUID, banner: String = L("banner.appointmentCancelled")) async -> Bool {
        let cancelled: Bool
        if isRemote {
            cancelled = await requests.write {
                try await repository.cancel(id)
                cancelledAppointmentIDs.insert(id)
                onCancelled(id)
                await requests.refreshAfterSave()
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
        guard isRemote else {
            markNoShow(id, noShow)
            return true
        }
        return await requests.write {
            try await repository.setNoShow(id, noShow)
            markNoShow(id, noShow)
            await requests.refreshAfterSave()
        }
    }

    /// Saves the master's note on one visit; an empty note removes it.
    @discardableResult
    func saveBookingNote(id: UUID, note: String) async -> Bool {
        let note = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isRemote else { setBookingNote(id, note); return true }
        return await requests.write {
            try await repository.saveNote(id, note)
            setBookingNote(id, note)
        }
    }

    /// What a completed visit came to, whole tenge; nil goes back to the services minus the discount.
    /// History totals, the client card and reports are re-read after it.
    @discardableResult
    func saveBookingAmount(id: UUID, amount: Int?) async -> Bool {
        guard isRemote else { setBookingAmount(id, amount); return true }
        return await requests.write {
            try await repository.setAmount(id, amount.map { $0 * 100 })
            setBookingAmount(id, amount)
            await requests.refreshAfterSave()
        }
    }

    /// Brings back a cancelled booking that has not started, if its time is still free.
    @discardableResult
    func restoreAppointment(id: UUID) async -> Bool {
        guard isRemote else { return restoreLocally(id) }
        return await requests.write {
            try await repository.restore(id)
            cancelledAppointmentIDs.remove(id)
            await requests.refreshAfterSave()
        }
    }

    private func markNoShow(_ id: UUID, _ noShow: Bool) {
        if noShow { noShowAppointmentIDs.insert(id) } else { noShowAppointmentIDs.remove(id) }
    }

    private func setBookingAmount(_ id: UUID, _ amount: Int?) {
        if let index = bookings.firstIndex(where: { $0.id == id }) { bookings[index].finalAmount = amount }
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
        let busy = activeBookings.filter { $0.id != id }.map { DateInterval(start: $0.start, end: $0.end) } + breaks.intervals(excludingChildrenOf: id)
        guard !busy.contains(where: { $0.start < until && $0.end > booking.start }) else {
            requests.report(TimeUnavailable())
            return false
        }
        cancelledAppointmentIDs.remove(id)
        breaks.restoreChild(of: booking)
        return true
    }

    private struct TimeUnavailable: LocalizedError {
        var errorDescription: String? { Strings.NewAppointment.timeUnavailableMessage }
    }

    // MARK: Updates from the session and the other stores

    func setMonthDone(_ count: Int) { monthDone = count }

    /// Replaces the booking in place or appends it, and sets its cancelled and no-show flags from the status.
    func upsert(_ event: BackendEvent) {
        let next = Booking(event: event)
        if let index = bookings.firstIndex(where: { $0.id == event.id }) { bookings[index] = next }
        else { bookings.append(next) }
        if event.status == "cancelled" { cancelledAppointmentIDs.insert(event.id) } else { cancelledAppointmentIDs.remove(event.id) }
        if event.status == "no_show" { noShowAppointmentIDs.insert(event.id) } else { noShowAppointmentIDs.remove(event.id) }
    }

    /// Home keeps cancelled and no-show rows and pending ones. A day request replaces everything still on the calendar.
    func replaceDay(_ day: String, events: [BackendEvent], keepHistory: Bool) {
        bookings.removeAll { booking in
            BackendDate.day(booking.start) == day && (keepHistory
                ? !booking.isPending && !cancelledAppointmentIDs.contains(booking.id) && !noShowAppointmentIDs.contains(booking.id)
                : !cancelledAppointmentIDs.contains(booking.id) && !noShowAppointmentIDs.contains(booking.id))
        }
        for event in events where event.kind == "booking" { upsert(event) }
    }

    /// A page of history: its bookings join the list and the month's count is set.
    func apply(_ page: HistoryPage) {
        for event in page.items { upsert(event) }
        monthDone = page.monthDone
    }

    /// The waiting requests: pending bookings that are gone leave the list, every item is stored.
    func applyRequests(_ items: [BackendEvent]) {
        let ids = Set(items.map(\.id))
        bookings.removeAll { $0.isPending && !ids.contains($0.id) }
        for event in items { upsert(event) }
    }

    /// A request was confirmed.
    func markConfirmed(_ id: UUID) {
        guard let index = bookings.firstIndex(where: { $0.id == id }) else { return }
        bookings[index].isPending = false
    }

    func reset() {
        bookings = []
        cancelledAppointmentIDs = []
        noShowAppointmentIDs = []
        monthDone = 0
    }
}
