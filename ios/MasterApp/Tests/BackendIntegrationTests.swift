import Foundation

@MainActor
final class TestSessionStore: SessionStore {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ session: StoredSession) throws { value = session }
    func clear() throws { value = nil }
}

@main
struct BackendIntegrationTests {
    static func check(_ condition: Bool, _ message: String) {
        if !condition { fatalError(message) }
    }
    @MainActor
    static func main() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let url = environment["MASTERAPP_TEST_URL"].flatMap(URL.init(string:)),
              let codePath = environment["MASTERAPP_TEST_CODE_PATH"] else { fatalError("Use npm run test:ios from backend") }
        let store = TestSessionStore()
        let api = BackendClient(baseURL: url, store: store)
        let state = AppState(backend: api)
        await state.restoreSession()
        check(state.screen == .auth && !state.isRestoringSession, "A new install opens phone entry")
        check(state.clients.isEmpty && state.todayAppointments.isEmpty, "Live mode must not leak demo records")
        check(await state.requestCode(phone: "+77000000001"), state.lastError ?? "Request code failed")
        let codes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: codePath)))
        check(await state.verifyCode(codes["+77000000001"]!), state.lastError ?? "Verify failed")
        check(state.screen == .registration, "A new account goes to registration; empty server profile decodes")
        check(store.value != nil, "Successful authentication saves a session")

        var draft = RegistrationDraft()
        draft.firstName = "Swift"; draft.lastName = "Integration"; draft.city = "Алматы"
        draft.selectedWeekdays = Set(0...6)
        let catalogID = UUID()
        draft.services = [MockService(id: catalogID, name: "Маникюр", duration: "60 min", price: "7 000 ₸")]
        check(await state.saveProfile(draft), state.lastError ?? "Profile failed")
        state.completeRegistration()
        check(state.registrationDraft.services.first?.id == catalogID, "Service IDs survive server round-trip")
        let profile = try BackendProfile(state.registrationDraft)
        check(profile.services[0].priceMinor == 700000 && profile.services[0].minutes == 60, "Money and localized duration round-trip without changes")
        check(profile.dateOfBirth == nil && profile.specialization == nil, "Nullable profile fields round-trip")

        let clientID = UUID()
        check(await state.saveClient(id: clientID, name: "Клиент Swift", phone: "8 (700) 000-00-03", note: "Важная заметка"), state.lastError ?? "Client failed")
        let client = state.clients.first!
        check(client.id == clientID && client.phone == "+77000000003", "Client ID is stable and phone is canonical")
        check(state.clients.count == 1, "No demo contacts are added")
        let tomorrow = BookingCalendar.calendar.date(byAdding: .day, value: 2, to: Date())!
        let start = BookingCalendar.date(on: tomorrow, minute: 600)!
        let later = BookingCalendar.calendar.date(byAdding: .day, value: 28, to: start)!
        let service = BookingService(id: catalogID, name: "Маникюр", minutes: 60, price: 7000)
        check(await state.saveBookings(client: client, services: [service], starts: [start, later], note: "Заметка визита", remindClient: false), state.lastError ?? "Booking failed")
        check(state.bookings.count == 2 && state.scheduleEntries(on: start).count == 1, "A recurring series appears in the schedule")
        check(state.clients.first?.upcomingVisit != nil, "Client card has a real upcoming visit")
        check(!state.availableStarts(on: start, minutes: 60).contains(start), "Saved appointment occupies its slot")
        let firstID = state.bookings.first { $0.start == start }!.id

        let restored = AppState(backend: BackendClient(baseURL: url, store: store))
        await restored.restoreSession()
        check(restored.screen == .home && !restored.isRestoringSession, "Saved session skips code entry")
        check(restored.bookings.contains { $0.id == firstID }, "Appointments survive rebuilding app state")
        check(restored.registrationDraft.firstName == "Swift" && restored.clients.first?.id == clientID, "Profile and clients reload")
        check(await restored.cancelSavedAppointment(id: firstID), restored.lastError ?? "Cancel failed")
        check(restored.scheduleEntries(on: start).isEmpty && restored.scheduleEntries(on: later).count == 1, "Cancelling one occurrence leaves the next one")
        check(restored.availableStarts(on: start, minutes: 60).contains(start), "Cancellation frees the slot")
        check(await restored.saveBookings(client: client, services: [service], starts: [start], note: "Новая запись", remindClient: false), restored.lastError ?? "Rebooking failed")
        check(restored.scheduleEntries(on: start).count == 1, "Intentional rebooking gets a new attempt")
        let breakStart = start.addingTimeInterval(3600)
        check(await restored.saveBreak(start: breakStart, minutes: 30), restored.lastError ?? "Break failed")
        check(restored.addedBreaks.count == 1, "Break persisted")
        check(await restored.saveDayClosed(start, closed: true), restored.lastError ?? "Close day failed")
        check(restored.isDayClosed(start) && restored.availableStarts(on: start, minutes: 30).isEmpty, "Closed day blocks new bookings")
        check(restored.scheduleEntries(on: start).count == 2, "Closing a day keeps its existing booking and break visible")
        check(await restored.saveDayClosed(start, closed: false), restored.lastError ?? "Reopen failed")

        var changedHours = draft
        changedHours.workStart = RegistrationDraft.defaultTime(12, 0)
        check(await restored.saveProfile(changedHours), "Changed working hours are saved")
        check(restored.timelineRange(on: start)?.lowerBound == 600, "Earlier saved appointments remain inside the timeline")
        let weekday = (BookingCalendar.calendar.component(.weekday, from: start) + 5) % 7
        changedHours.selectedWeekdays.remove(weekday)
        check(await restored.saveProfile(changedHours), "Changed working days are saved")
        check(restored.timelineRange(on: start) == 600..<690, "Bookings and breaks stay visible on a newly non-working day")
        check(restored.availableStarts(on: start, minutes: 30).isEmpty, "Visible old appointments do not make a non-working day bookable")
        check(await restored.saveProfile(draft), "Original hours restored")

        let other = AppState(backend: BackendClient(baseURL: url, store: TestSessionStore()))
        await other.restoreSession()
        check(await other.requestCode(phone: "+77000000002"), other.lastError ?? "Second login failed")
        let updatedCodes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: codePath)))
        check(await other.verifyCode(updatedCodes["+77000000002"]!), other.lastError ?? "Second verify failed")
        check(other.clients.isEmpty && other.bookings.isEmpty, "Another master cannot see the first master's workspace")
        check(!(await other.cancelSavedAppointment(id: firstID)), "Another master cannot cancel the first master's appointment")

        let expiredStore = TestSessionStore()
        expiredStore.value = StoredSession(token: "expired", expiresAt: .distantPast, masterID: UUID())
        let expired = AppState(backend: BackendClient(baseURL: url, store: expiredStore))
        await expired.restoreSession()
        check(expired.screen == .auth && expiredStore.value == nil, "Expired local session is removed")
        let token = store.value!.token
        check(await restored.signOut(), restored.lastError ?? "Logout failed")
        check(store.value == nil && restored.screen == .auth && restored.clients.isEmpty, "Logout clears credentials and private UI state")
        var revokedRequest = URLRequest(url: url.appendingPathComponent("workspace"))
        revokedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: revokedRequest)
        check((response as? HTTPURLResponse)?.statusCode == 401, "Logout also revokes the server session")
        check(await other.signOut(), "Second account logout")
        print("iOS state ↔ NestJS ↔ PostgreSQL: authentication, profile, clients, series, cancellation, breaks, closed days, restored session, tenant isolation and logout passed")
    }
}
