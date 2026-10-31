import Combine
import Foundation

/// Host-side checks of BookingsStore in the mock session: the local twins of cancel, restore,
/// no-show and note, the status order, sign-out, and the ViewModels that read the store.
/// Requests through the real BackendClient (paths, bodies, refreshes, stale reads, day
/// replacement) are pinned in BackendTransportTests.
@main
struct BookingsStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    /// A server event that started [hoursAgo] hours ago and lasted an hour.
    private static func pastEvent(_ id: UUID, hoursAgo: Double, status: String, phone: String) throws -> BackendEvent {
        let start = Date().addingTimeInterval(-hoursAgo * 3600)
        let json: [String: Any] = ["id": id.uuidString, "kind": "booking", "clientName": "Client", "clientPhone": phone,
                                   "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(3600)),
                                   "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 60, "priceMinor": 500_000]] as [[String: Any]],
                                   "note": "", "remindClient": false, "status": status]
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = BackendDate.parse(string) else { throw BackendError.invalidResponse }
            return date
        }
        return try decoder.decode(BackendEvent.self, from: JSONSerialization.data(withJSONObject: json))
    }

    @MainActor
    static func main() async throws {
        let state = AppDependencies()
        state.profile.draft.selectedWeekdays = Set(0...6)
        let store = state.bookingsStore
        let calendar = BookingCalendar.calendar
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date()))!
        let services = [BookingService(name: "Test service", minutes: 30, price: 1000)]
        let client = ClientMocks.all[0]
        func book(minute: Int, buffer: Int = 0) -> Booking {
            let start = BookingCalendar.date(on: tomorrow, minute: minute)!
            check(state.newAppointmentStore.createBookings(client: client, services: services, starts: [start], note: "", remindClient: false, bufferMinutes: buffer),
                  "A booking at minute \(minute) is created")
            return store.bookings.last!
        }

        check(!store.isRemote && store.pendingBookings.isEmpty, "The mock session is local and has no waiting requests")

        // Restore: a visit that was not cancelled needs nothing; the break comes back with the visit.
        let first = book(minute: 600, buffer: 15)
        check(state.breaksStore.breaks.contains { $0.parentID == first.id }, "A booking with a buffer adds its break")
        check(await store.restoreAppointment(id: first.id), "Restoring a visit that is not cancelled succeeds")
        check(await store.restoreAppointment(id: UUID()), "An unknown id is not cancelled, so there is nothing to restore")
        check(store.cancelAppointment(id: first.id) && !state.breaksStore.breaks.contains { $0.parentID == first.id }, "Cancelling frees the break")
        check(await store.restoreAppointment(id: first.id) && store.cancelledAppointmentIDs.isEmpty, "A free time restores the visit")
        check(state.breaksStore.breaks.filter { $0.parentID == first.id }.count == 1, "Restoring puts the visit's break back once")

        // Restore: another booking in the way.
        check(store.cancelAppointment(id: first.id), "The first visit is cancelled again")
        let taker = book(minute: 600)
        check(!(await store.restoreAppointment(id: first.id)), "A taken time refuses the restore")
        check(state.session.lastError == Strings.NewAppointment.timeUnavailableMessage, "The refusal says the time is unavailable")
        check(store.cancelledAppointmentIDs == [first.id], "A refused restore leaves the visit cancelled")

        // Restore: a break that is not its own in the way.
        let blocked = book(minute: 660)
        check(store.cancelAppointment(id: blocked.id), "The second visit is cancelled")
        check(state.scheduleStore.addBreak(start: BookingCalendar.date(on: tomorrow, minute: 660)!, minutes: 30), "A break takes the freed time")
        check(!(await store.restoreAppointment(id: blocked.id)) && store.cancelledAppointmentIDs.contains(blocked.id), "A foreign break refuses the restore")

        // No-show: the visit leaves the timeline and stays in the full list.
        let tomorrowEntries = { state.scheduleStore.scheduleEntries(on: tomorrow) }
        check(tomorrowEntries().contains { $0.id == taker.id }, "A booked visit is on the timeline")
        check(await store.setNoShow(id: taker.id, true) && store.noShowAppointmentIDs == [taker.id], "A no-show is marked")
        check(!tomorrowEntries().contains { $0.id == taker.id }, "A no-show leaves the timeline")
        check(state.scheduleStore.scheduleEntries(on: tomorrow, includeInactive: true).first { $0.id == taker.id }?.status == .noShow,
              "A no-show stays in the full list with its status")
        check(await store.setNoShow(id: taker.id, false) && store.noShowAppointmentIDs.isEmpty && tomorrowEntries().contains { $0.id == taker.id },
              "Restoring a no-show brings the visit back")

        // Note: trimmed, empty removes it, an unknown id changes nothing.
        check(await store.saveBookingNote(id: taker.id, note: "  Bring a sample \n") && store.booking(id: taker.id)?.note == "Bring a sample", "A note is trimmed")
        check(await store.saveBookingNote(id: taker.id, note: "   ") && store.booking(id: taker.id)?.note == "", "An empty note removes the note")
        let count = store.bookings.count
        check(await store.saveBookingNote(id: UUID(), note: "Lost") && store.bookings.count == count, "A note for an unknown id changes nothing")

        // Status order: cancelled, no-show, pending, then done or upcoming by the end time.
        let late = book(minute: 690)
        check(store.appointmentStatus(late, now: late.start.addingTimeInterval(-60)) == .upcoming, "Before the end a visit is upcoming")
        check(store.appointmentStatus(late, now: late.end) == .done, "From the end a visit is done")
        var waiting = late
        waiting.isPending = true
        check(store.appointmentStatus(waiting, now: late.end) == .pending, "A waiting request is pending")
        check(await store.setNoShow(id: late.id, true) && store.appointmentStatus(late, now: late.end) == .noShow, "A no-show reads as a no-show")
        check(store.cancelAppointment(id: late.id) && store.appointmentStatus(late, now: late.end) == .cancelled, "Cancelled wins over no-show")

        // Restore: a visit that has already started cannot come back, and stays cancelled.
        let started = UUID()
        store.upsert(try pastEvent(started, hoursAgo: 5, status: "cancelled", phone: "+77000000099"))
        check(store.cancelledAppointmentIDs.contains(started), "A past cancelled booking is seeded")
        check(!(await store.restoreAppointment(id: started)) && store.cancelledAppointmentIDs.contains(started), "A visit that has started is not restored")

        // The client card reads the next visit and the past visits from the store.
        let detail = ClientDetailViewModel(client: client, store: state.clientsStore, bookings: store)
        check(detail.nextBooking?.id == taker.id, "The next visit is the client's earliest active future booking")
        let done = UUID(), missed = UUID(), dropped = UUID()
        store.upsert(try pastEvent(done, hoursAgo: 5, status: "completed", phone: client.phone))
        store.upsert(try pastEvent(missed, hoursAgo: 8, status: "no_show", phone: client.phone))
        store.upsert(try pastEvent(dropped, hoursAgo: 12, status: "cancelled", phone: client.phone))
        check(detail.pastVisits.map(\.id) == [done, missed, dropped], "Past visits are completed, missed and past cancelled ones, newest first")
        check(detail.matches(store.booking(id: dropped)!, .cancelled) && !detail.matches(store.booking(id: done)!, .cancelled)
              && detail.matches(store.booking(id: missed)!, .noShow) && !detail.matches(store.booking(id: done)!, .notes),
              "The history filters follow the status and the note")

        // The History screen's list is the store's list, and both ViewModels redraw when it changes.
        let history = HistoryViewModel(store: state.historyStore, bookings: store)
        let viaStore = history.entries(period: .all).map(\.id)
        let explicit = history.entries(bookings: store.bookings, cancelled: store.cancelledAppointmentIDs, noShow: store.noShowAppointmentIDs, period: .all).map(\.id)
        check(!viaStore.isEmpty && viaStore == explicit, "The History entries come from the bookings store")
        var detailChanges = 0, historyChanges = 0
        let detailSink = detail.objectWillChange.sink { detailChanges += 1 }
        let historySink = history.objectWillChange.sink { historyChanges += 1 }
        store.setMonthDone(3)
        check(detailChanges == 1 && historyChanges == 1, "A bookings change redraws the client card and History")
        detailSink.cancel()
        historySink.cancel()

        // Sign-out empties the list, both sets and the month's count.
        store.setMonthDone(5)
        state.session.logOut()
        check(store.bookings.isEmpty && store.cancelledAppointmentIDs.isEmpty && store.noShowAppointmentIDs.isEmpty && store.monthDone == 0,
              "Sign-out empties the bookings, both sets and the month's count")
        print("Bookings store: mock cancel, restore, no-show, note, status order and reset passed")
    }
}
