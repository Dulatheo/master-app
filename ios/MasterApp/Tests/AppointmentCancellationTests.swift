import Foundation

/// Host-side integration checks of the real dependencies, without an iOS simulator.
@main
struct AppointmentCancellationTests {
    @MainActor
    static func main() {
        let state = AppDependencies()
        state.profile.draft.selectedWeekdays = Set(0...6)
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let mock = HomeMocks.todayAppointments[0]
        let mockStart = BookingCalendar.date(on: today, minute: 600)!
        let breakID = ScheduleMocks.todayEntries.first(where: \.isBreak)!.id
        let originalCount = state.scheduleStore.todayAppointments.count

        assert(!state.scheduleStore.availableStarts(on: today, minutes: 30, now: today).contains(mockStart))
        assert(state.bookingsStore.cancelAppointment(id: mock.id))
        assert(state.scheduleStore.todayAppointments.count == originalCount - 1)
        assert(!state.scheduleStore.todayAppointments.contains(where: { $0.id == mock.id }))
        assert(!state.scheduleStore.scheduleEntries(on: today).contains(where: { $0.id == mock.id }))
        assert(state.scheduleStore.availableStarts(on: today, minutes: 30, now: today).contains(mockStart))
        assert(!state.bookingsStore.cancelAppointment(id: mock.id), "Repeated cancellation is a no-op")
        assert(!state.bookingsStore.cancelAppointment(id: UUID()))
        assert(!state.bookingsStore.cancelAppointment(id: breakID), "Appointment cancellation cannot remove breaks")
        assert(state.scheduleStore.scheduleEntries(on: today).contains(where: { $0.id == breakID }))
        state.scheduleStore.setDayClosed(today, closed: true)
        state.scheduleStore.setDayClosed(today, closed: false)
        assert(!state.scheduleStore.todayAppointments.contains(where: { $0.id == mock.id }))

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today)!
        let start = BookingCalendar.date(on: tomorrow, minute: 600)!
        let next = calendar.date(byAdding: .day, value: 7, to: start)!
        let services = [BookingService(name: "Test service", minutes: 30, price: 1000)]
        let client = ClientMocks.all[0]
        for date in [start, next] { assert(state.newAppointmentStore.createBookings(client: client, services: services, starts: [date], note: "", remindClient: false)) }
        let firstID = state.bookingsStore.bookings[0].id
        let nextID = state.bookingsStore.bookings[1].id
        assert(!state.scheduleStore.availableStarts(on: start, minutes: 30).contains(start))
        assert(state.bookingsStore.cancelAppointment(id: firstID))
        assert(state.scheduleStore.scheduleEntries(on: start).isEmpty)
        assert(state.scheduleStore.scheduleEntries(on: next).contains(where: { $0.id == nextID }))
        assert(state.scheduleStore.availableStarts(on: start, minutes: 30).contains(start))
        assert(state.bookingsStore.bookings.count == 2, "Cancellation retains the original session data")
        assert(state.newAppointmentStore.createBookings(client: client, services: services, starts: [start], note: "", remindClient: false))
        state.session.logOut()
        assert(state.bookingsStore.cancelledAppointmentIDs.isEmpty)
        assert(state.scheduleStore.todayAppointments.count == originalCount)
        print("Appointment cancellation: Home/Schedule sync, freed slots, independent appointments, breaks, idempotence and reset passed")
    }
}
