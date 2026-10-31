import Combine
import Foundation

/// Host-side checks of NewAppointmentStore in the mock session: opening the sheet, the service
/// catalog, "Repeat", local booking creation and its refusals, the banner that follows, and redraws.
/// Requests through the real BackendClient (the body, the id check, the refresh) are pinned in
/// BackendTransportTests.
@main
struct NewAppointmentFlowTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    @MainActor
    private final class MemorySession: SessionStore {
        var value: StoredSession?
        func read() throws -> StoredSession? { value }
        func write(_ session: StoredSession) throws { value = session }
        func clear() throws { value = nil }
    }

    @MainActor
    static func main() async throws {
        let calendar = BookingCalendar.calendar
        let today = calendar.startOfDay(for: Date())
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today)!
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let later = calendar.date(byAdding: .day, value: 2, to: today)!
        func at(_ day: Date, _ minute: Int) -> Date { BookingCalendar.date(on: day, minute: minute)! }

        let state = AppDependencies()
        state.profile.draft.selectedWeekdays = Set(0...6)
        let store = state.newAppointmentStore
        let schedule = state.scheduleStore
        let bookings = state.bookingsStore
        let clients = state.clientsStore
        let breaks = state.breaksStore
        let known = ClientMocks.all[0]
        let service = [BookingService(name: "Test service", minutes: 30, price: 1000)]

        // Opening the sheet: the date is never in the past, and a time is kept only on the date.
        check(!store.isPresented, "The sheet starts closed")
        store.open(date: yesterday)
        check(store.isPresented && store.date == today && store.start == nil && store.client == nil && store.services.isEmpty, "A past date opens on today")
        store.open(date: tomorrow, start: at(yesterday, 600))
        check(store.date == today && store.start == nil, "A time in the past is dropped with its date")
        store.open(client: known, start: at(tomorrow, 600), services: service)
        check(store.date == tomorrow && store.start == at(tomorrow, 600), "A time on a future day is kept with its date")
        check(store.client?.id == known.id && store.services == service, "The client and the services are passed through")
        store.isPresented = false

        // The catalog: samples in the mock session until the profile has services; nothing from a real session without them.
        check(store.catalog.map(\.id) == NewAppointmentMocks.services.map(\.id), "The mock session offers the sample services")
        let cut = MockService(name: "Cut", duration: "45 мин", price: "9 000 ₸")
        let color = MockService(name: "Color", duration: "1 ч 30 мин", price: "12 000 ₸")
        state.profile.draft.services = [cut, color]
        check(store.catalog == [cut, color], "The profile's services replace the samples")
        let real = AppDependencies(backend: BackendClient(baseURL: URL(string: "http://127.0.0.1:1/v1"), store: MemorySession()))
        check(real.newAppointmentStore.catalog.isEmpty, "A real session without services offers none")

        // Repeat: the visit's services at today's catalog.
        let byID = BookingService(id: cut.id, name: "Old name", minutes: 20, price: 1)
        let byName = BookingService(name: "Color", minutes: 20, price: 1)
        let gone = BookingService(name: "Gone", minutes: 20, price: 5)
        let repeated = store.repeatServices(of: Booking(clientName: "A", clientPhone: "+77000000001", start: at(tomorrow, 600),
                                                        services: [byID, byName, gone], note: "", remindClient: false))
        check(repeated[0].id == cut.id && repeated[0].name == "Cut" && repeated[0].minutes == 45 && repeated[0].price == 9000, "A service found by id takes the catalog's name, length and price")
        check(repeated[1].id == color.id && repeated[1].minutes == 90 && repeated[1].price == 12000, "A service found by name takes the catalog's values")
        check(repeated[2] == gone && repeated[2].minutes == 20 && repeated[2].price == 5, "A service no longer offered keeps its own")
        state.profile.draft.services = [MockService(name: "Quick", duration: "3 мин", price: "free")]
        let quick = BookingService(name: "Quick", minutes: 30, price: 777)
        let floored = store.repeatServices(of: Booking(clientName: "A", clientPhone: "+77000000001", start: at(tomorrow, 600),
                                                       services: [quick], note: "", remindClient: false))
        check(floored[0].minutes == 5 && floored[0].price == 777, "A short length becomes 5 minutes and a price without digits keeps the old one")
        state.profile.draft.services = []

        // Refusals change nothing.
        func snapshot() -> [Int] { [bookings.bookings.count, clients.clients.count, breaks.breaks.count] }
        let stranger = Client(name: "New Client", phone: "+77000000123", initials: "NC", segment: nil, visitCount: 0, lastVisit: "—",
                              totalSpent: "—", averageCheck: "—", upcomingVisit: nil, note: nil, visitHistory: [])
        let before = snapshot()
        func refused(_ services: [BookingService], _ starts: [Date], buffer: Int = 0, _ message: String) {
            check(!store.createBookings(client: stranger, services: services, starts: starts, note: "", remindClient: false, bufferMinutes: buffer), message)
            check(snapshot() == before && !clients.clients.contains { $0.id == stranger.id }, message + " and changes nothing")
        }
        refused(service, [], "No starts are refused")
        refused([], [at(later, 600)], "No services are refused")
        refused([BookingService(name: "Short", minutes: 4, price: 1000)], [at(later, 600)], "4 minutes are refused")
        refused([BookingService(name: "Long", minutes: 721, price: 1000)], [at(later, 600)], "721 minutes are refused")
        refused([BookingService(name: "Dear", minutes: 30, price: 10_000_001)], [at(later, 600)], "A price above 10 000 000 is refused")
        refused(service, [at(later, 540)], "A time before opening is refused")
        refused(service, [at(later, 600), at(later, 645)], buffer: 30, "Two starts that overlap once the break counts are refused")
        check(store.createBookings(client: known, services: service, starts: [at(later, 660)], note: "", remindClient: false), "A free time is booked")
        let afterOne = snapshot()
        check(!store.createBookings(client: stranger, services: service, starts: [at(later, 660)], note: "", remindClient: false)
              && snapshot() == afterOne && !clients.clients.contains { $0.id == stranger.id }, "A taken time is refused and changes nothing")

        // A booking: the client joins once, the note is trimmed, the break follows, the banner and the reveal are set.
        check(store.createBookings(client: stranger, services: service, starts: [at(later, 720), at(later, 780)], note: "  Note \n", remindClient: true, bufferMinutes: 15),
              "Two visits with a break are booked")
        let created = Array(bookings.bookings.suffix(2))
        check(clients.clients.filter { $0.id == stranger.id }.count == 1 && clients.clients.first?.id == stranger.id, "A new client joins the roster once, first")
        check(created.map(\.start) == [at(later, 720), at(later, 780)] && created.allSatisfy { $0.note == "Note" && $0.remindClient && $0.bufferMinutes == 15 }, "The visits keep their values, with a trimmed note")
        check(created.allSatisfy { visit in breaks.breaks.contains { $0.parentID == visit.id && $0.start == visit.end && $0.minutes == 15 } }, "Each visit gets its break")
        check(store.createdAppointmentToReveal == created[0].id && schedule.scheduleDate == at(later, 720), "The first visit is revealed and the Schedule moves to it")
        check(store.appointmentNotice == L("banner.appointmentsAdded"), "Several visits say so")
        check(store.createBookings(client: stranger, services: service, starts: [at(later, 960)], note: "", remindClient: false), "A single visit is booked")
        check(store.appointmentNotice == L("banner.appointmentAdded") && clients.clients.filter { $0.id == stranger.id }.count == 1, "One visit says so and the client is not added twice")

        // The sheet's dismissal takes the banner once.
        let revealBefore = store.createdAppointmentToReveal
        let taken = store.takeNotice()
        check(revealBefore != nil && taken?.text == L("banner.appointmentAdded") && taken?.reveal == revealBefore, "Dismissal takes the banner and the block to reveal")
        check(store.takeNotice() == nil && store.createdAppointmentToReveal == nil, "The banner is taken only once")
        check(store.createBookings(client: known, services: service, starts: [at(later, 1020)], note: "", remindClient: false), "Another visit is booked")
        store.clearPendingReveal()
        check(store.appointmentNotice == nil && store.createdAppointmentToReveal == nil && store.takeNotice() == nil, "The timeline clears the generic banner")

        // The mock session saves locally: no busy lock, no error.
        let saved = await store.saveBookings(client: known, services: service, starts: [at(later, 1080)], note: "", remindClient: false)
        check(saved && !state.session.isBusy && state.session.lastError == nil, "The mock session saves without the busy lock or an error")
        let refusedSave = await store.saveBookings(client: known, services: service, starts: [at(later, 1080)], note: "", remindClient: false)
        check(!refusedSave && state.session.lastError == nil, "A refused local save leaves no error")

        // "Add service" appends to the profile draft and saves it; the outcome tells the sheet what to do.
        let model = state.newAppointmentViewModel
        let servicesBefore = model.profileServices
        check(await model.saveAddedService(before: servicesBefore) == .unchanged && state.profile.draft.services == servicesBefore,
              "Closing Add service without adding anything changes and saves nothing")
        let added = MockService(name: "Peeling", duration: "30 мин", price: "5 000 ₸")
        state.profile.draft.services = servicesBefore + [added]
        check(await model.saveAddedService(before: servicesBefore) == .saved(selectable: added) && !state.session.isBusy && state.session.lastError == nil,
              "A saved service comes back as selectable when the catalog has it")
        check(await model.saveAddedService(before: state.profile.draft.services) == .unchanged, "A service that was already there is not an addition")
        state.profile.draft.services = []

        // The real session's save fails here (nothing listens), so the services are rolled back.
        let offline = AppDependencies(backend: BackendClient(baseURL: URL(string: "http://127.0.0.1:1/v1"), store: MemorySession()))
        let keep = MockService(name: "Keep", duration: "30 мин", price: "1 000 ₸")
        offline.profile.draft.services = [keep]
        offline.profile.draft.services.append(added)
        check(await offline.newAppointmentViewModel.saveAddedService(before: [keep]) == .failed
              && offline.profile.draft.services == [keep] && offline.session.lastError != nil && !offline.session.isBusy,
              "A failed save rolls the services back and shows the error")

        // The screens that observe the store redraw when it or the profile change.
        var redraws = 0
        let sink = store.objectWillChange.sink { redraws += 1 }
        store.open(client: known)
        check(redraws > 0, "A sheet change redraws the store's observers")
        redraws = 0
        state.profile.draft.services = [cut]
        check(redraws > 0, "A profile change redraws the store's observers")
        sink.cancel()
        print("New appointment flow: open, catalog, repeat, create, refusals, banner and redraws passed")
    }
}
