import Foundation

/// Host-side integration checks of the real AppState, without an iOS simulator.
@main
struct AppointmentCancellationTests {
    @MainActor
    static func main() {
        let state = AppState()
        state.registrationDraft.selectedWeekdays = Set(0...6)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let mock = HomeMocks.todayAppointments[0]
        let mockStart = BookingCalendar.date(on: today, minute: 600)!
        let breakID = ScheduleMocks.todayEntries.first(where: \.isBreak)!.id
        let originalCount = state.todayAppointments.count

        assert(!state.availableStarts(on: today, minutes: 30, now: today).contains(mockStart))
        assert(state.cancelAppointment(id: mock.id))
        assert(state.todayAppointments.count == originalCount - 1)
        assert(!state.todayAppointments.contains(where: { $0.id == mock.id }))
        assert(!state.scheduleEntries(on: today).contains(where: { $0.id == mock.id }))
        assert(state.availableStarts(on: today, minutes: 30, now: today).contains(mockStart))
        assert(!state.cancelAppointment(id: mock.id), "Repeated cancellation is a no-op")
        assert(!state.cancelAppointment(id: UUID()))
        assert(!state.cancelAppointment(id: breakID), "Appointment cancellation cannot remove breaks")
        assert(state.scheduleEntries(on: today).contains(where: { $0.id == breakID }))
        state.setDayClosed(today, closed: true)
        state.setDayClosed(today, closed: false)
        assert(!state.todayAppointments.contains(where: { $0.id == mock.id }))

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let start = BookingCalendar.date(on: tomorrow, minute: 600)!
        let next = calendar.date(byAdding: .day, value: 7, to: start)!
        let services = [BookingService(name: "Test service", minutes: 30, price: 1000)]
        let client = ClientMocks.all[0]
        for date in [start, next] { assert(state.createBookings(client: client, services: services, starts: [date], note: "", remindClient: false)) }
        let firstID = state.bookings[0].id
        let nextID = state.bookings[1].id
        assert(!state.availableStarts(on: start, minutes: 30).contains(start))
        assert(state.cancelAppointment(id: firstID))
        assert(state.scheduleEntries(on: start).isEmpty)
        assert(state.scheduleEntries(on: next).contains(where: { $0.id == nextID }))
        assert(state.availableStarts(on: start, minutes: 30).contains(start))
        assert(state.bookings.count == 2, "Cancellation retains the original session data")
        assert(state.createBookings(client: client, services: services, starts: [start], note: "", remindClient: false))
        state.logOut()
        assert(state.cancelledAppointmentIDs.isEmpty)
        assert(state.todayAppointments.count == originalCount)
        print("Appointment cancellation: Home/Schedule sync, freed slots, independent appointments, breaks, idempotence and reset passed")
    }
}
