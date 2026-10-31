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
        let state = AppDependencies(backend: api)
        await state.session.restoreSession()
        check(state.router.screen == .auth && !state.session.isRestoringSession, "A new install opens phone entry")
        check(state.clientsStore.clients.isEmpty && state.scheduleStore.todayAppointments.isEmpty, "Live mode must not leak demo records")
        check(await state.session.requestCode(phone: "+77000000001"), state.session.lastError ?? "Request code failed")
        let codes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: codePath)))
        check(await state.session.verifyCode(codes["+77000000001"]!), state.session.lastError ?? "Verify failed")
        check(state.router.screen == .registration, "A new account goes to registration; empty server profile decodes")
        check(store.value != nil, "Successful authentication saves a session")

        var draft = RegistrationDraft()
        draft.firstName = "Swift"; draft.lastName = "Integration"; draft.city = "Алматы"
        draft.selectedWeekdays = Set(0...6)
        let photoData = try Data(contentsOf: URL(fileURLWithPath: environment["MASTERAPP_TEST_PHOTO_PATH"]!))
        let avatar = ProfilePhoto(data: photoData)
        draft.photos = ProfilePhotos(avatar: avatar)
        let saturday = 5
        draft.dayHours = [saturday: DayHours(start: RegistrationDraft.defaultTime(10, 0), end: RegistrationDraft.defaultTime(15, 0))]
        let catalogID = UUID()
        draft.services = [MockService(id: catalogID, name: "Маникюр", duration: "60 min", price: "7 000 ₸")]
        check(await state.profile.save(draft), state.session.lastError ?? "Profile failed")
        check(state.bookingSettingsStore.bookingPage?.enabled == true, "Online booking is enabled by default")
        check(await state.bookingSettingsStore.setEnabled(true), state.session.lastError ?? "Enable booking page failed")
        check(state.bookingSettingsStore.bookingPage?.enabled == true && state.bookingSettingsStore.bookingURL?.path.hasPrefix("/book/m-") == true, "Published page uses actual API origin and stable slug")
        check(state.bookingSettingsStore.bookingPage?.autoConfirm == false, "New web requests need approval by default")
        check(state.bookingSettingsStore.bookingPage?.clientsOnly != true, "Online booking is open to new clients by default")
        let publishedURL = state.bookingSettingsStore.bookingURL
        check(await state.bookingSettingsStore.setEnabled(false), "Disable booking page failed")
        check(state.bookingSettingsStore.bookingURL == publishedURL, "Toggling publication preserves the link")
        state.registration.completeRegistration()
        check(state.profile.draft.services.first?.id == catalogID, "Service IDs survive server round-trip")
        let profile = try BackendProfile(state.profile.draft)
        check(profile.services[0].priceMinor == 700000 && profile.services[0].minutes == 60, "Money and localized duration round-trip without changes")
        check(profile.dateOfBirth == nil && profile.specialization == nil, "Nullable profile fields round-trip")
        check(profile.photos?.avatar?.id == avatar.id && profile.photos?.avatar?.data == nil, "Photo bytes become immutable server references after saving")
        check(profile.hours.days?.map(\.weekday) == [saturday] && profile.hours.days?.first?.start == 600 && profile.hours.days?.first?.end == 900, "Per-day hours survive saving")
        check(state.scheduleStore.bookingHours.range(weekday: saturday) == 600..<900 && state.scheduleStore.bookingHours.range(weekday: 0) == 600..<1200, "Per-day hours override the shared range")
        let savedImage = try await api.photoData(profile.photos!.avatar!)
        check(savedImage.prefix(2) == Data([0xff, 0xd8]), "Authenticated download returns a JPEG")
        draft = state.profile.draft // Subsequent text-only saves send photo IDs, not bytes.

        let clientID = UUID()
        check(await state.clientsStore.create(id: clientID, name: "Клиент Swift", phone: "8 (700) 000-00-03", note: "Важная заметка"), state.session.lastError ?? "Client failed")
        let client = state.clientsStore.clients.first!
        check(client.id == clientID && client.phone == "+77000000003", "Client ID is stable and phone is canonical")
        check(state.clientsStore.clients.count == 1, "No demo contacts are added")
        let tomorrow = BookingCalendar.calendar.date(byAdding: .day, value: 2, to: Date())!
        let start = BookingCalendar.date(on: tomorrow, minute: 600)!
        let later = BookingCalendar.calendar.date(byAdding: .day, value: 28, to: start)!
        let service = BookingService(id: catalogID, name: "Маникюр", minutes: 60, price: 7000)
        for date in [start, later] {
            check(await state.newAppointmentStore.saveBookings(client: client, services: [service], starts: [date], note: "Заметка визита", remindClient: false), state.session.lastError ?? "Booking failed")
        }
        check(state.bookingsStore.bookings.count == 2 && state.scheduleStore.scheduleEntries(on: start).count == 1, "Independent appointments appear in the schedule")
        await state.clientsStore.loadCard(client.id)
        check(state.clientsStore.card?.next != nil, "Client card has a real upcoming visit")
        check(!state.scheduleStore.availableStarts(on: start, minutes: 60).contains(start), "Saved appointment occupies its slot")
        let firstID = state.bookingsStore.bookings.first { $0.start == start }!.id

        let restored = AppDependencies(backend: BackendClient(baseURL: url, store: store))
        await restored.session.restoreSession()
        check(restored.router.screen == .home && !restored.session.isRestoringSession, "Saved session skips code entry")
        await restored.scheduleStore.loadDay(later)
        await restored.scheduleStore.loadDay(start)
        check(restored.bookingsStore.bookings.contains { $0.id == firstID }, "Appointments survive rebuilding app state")
        await restored.clientsStore.load()
        check(restored.profile.draft.firstName == "Swift" && restored.clientsStore.clients.first?.id == clientID, "Profile and clients reload")
        check(restored.profile.draft.photos.avatar?.id == avatar.id, "Saved photos survive rebuilding app state")
        check(restored.profile.draft.dayHours.keys.sorted() == [saturday], "Per-day hours survive rebuilding app state")
        let restoredImage = try await restored.session.backend!.photoData(restored.profile.draft.photos.avatar!)
        check(restoredImage == savedImage, "New app state fetches the same persisted image")
        check(await restored.bookingsStore.cancelSavedAppointment(id: firstID), restored.session.lastError ?? "Cancel failed")
        check(restored.scheduleStore.scheduleEntries(on: start).isEmpty && restored.scheduleStore.scheduleEntries(on: later).count == 1, "Cancelling one appointment leaves the other one")
        check(restored.scheduleStore.availableStarts(on: start, minutes: 60).contains(start), "Cancellation frees the slot")
        check(await restored.newAppointmentStore.saveBookings(client: client, services: [service], starts: [start], note: "Новая запись", remindClient: false), restored.session.lastError ?? "Rebooking failed")
        check(restored.scheduleStore.scheduleEntries(on: start).count == 1, "Intentional rebooking gets a new attempt")
        let breakStart = start.addingTimeInterval(3600)
        check(await restored.scheduleStore.saveBreak(start: breakStart, minutes: 30), restored.session.lastError ?? "Break failed")
        check(restored.breaksStore.breaks.count == 1, "Break persisted")
        check(await restored.scheduleStore.saveDayClosed(start, closed: true), restored.session.lastError ?? "Close day failed")
        check(restored.scheduleStore.isDayClosed(start) && restored.scheduleStore.availableStarts(on: start, minutes: 30).isEmpty, "Closed day blocks new bookings")
        check(restored.scheduleStore.scheduleEntries(on: start).count == 2, "Closing a day keeps its existing booking and break visible")
        check(await restored.scheduleStore.saveDayClosed(start, closed: false), restored.session.lastError ?? "Reopen failed")

        var changedHours = draft
        changedHours.dayHours = [:]
        changedHours.workStart = RegistrationDraft.defaultTime(12, 0)
        check(await restored.profile.save(changedHours), "Changed working hours are saved")
        check(restored.scheduleStore.timelineRange(on: start)?.lowerBound == 600, "Earlier saved appointments remain inside the timeline")
        let weekday = (BookingCalendar.calendar.component(.weekday, from: start) + 5) % 7
        changedHours.selectedWeekdays.remove(weekday)
        check(await restored.profile.save(changedHours), "Changed working days are saved")
        check(restored.scheduleStore.timelineRange(on: start) == 600..<690, "Bookings and breaks stay visible on a newly non-working day")
        check(restored.scheduleStore.availableStarts(on: start, minutes: 30).isEmpty, "Visible old appointments do not make a non-working day bookable")
        check(await restored.profile.save(draft), "Original hours restored")

        // Exercise real customer requests through the same API, then approve through the requests store.
        check(await restored.bookingSettingsStore.setEnabled(true), "Enable web booking")
        let customerSession = URLSession(configuration: .ephemeral)
        var cookie = ""
        var csrf = ""
        func customerCall(_ path: String, method: String = "GET", body: [String: Any]? = nil) async throws -> [String: Any] {
            var request = URLRequest(url: url.appendingPathComponent(path))
            request.httpMethod = method
            if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            if !cookie.isEmpty { request.setValue(cookie, forHTTPHeaderField: "Cookie") }
            if !csrf.isEmpty { request.setValue(csrf, forHTTPHeaderField: "X-CSRF-Token") }
            let (data, response) = try await customerSession.data(for: request)
            let http = response as! HTTPURLResponse
            check((200..<300).contains(http.statusCode), "Customer API failed: \(String(data: data, encoding: .utf8) ?? "")")
            if let value = http.value(forHTTPHeaderField: "Set-Cookie") { cookie = value.components(separatedBy: ";")[0] }
            return try JSONSerialization.jsonObject(with: data) as! [String: Any]
        }
        let customerChallenge = try await customerCall("customer/auth/request-code", method: "POST", body: ["phone": "+77000000002"])
        let customerCodes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: codePath)))
        let customerAuth = try await customerCall("customer/auth/verify", method: "POST", body: ["challengeId": customerChallenge["challengeId"]!, "code": customerCodes["+77000000002"]!])
        csrf = customerAuth["csrfToken"] as! String
        let webStart = BookingCalendar.calendar.date(byAdding: .day, value: 5, to: start)!
        let webPath = "customer/masters/\(restored.bookingSettingsStore.bookingPage!.slug)/bookings"
        var webBody: [String: Any] = ["requestId": UUID().uuidString, "serviceIds": [catalogID.uuidString], "start": BackendDate.string(webStart), "name": "Клиент Веб", "note": "Из браузера", "expectedTotalMinor": 700000, "expectedMinutes": 60]
        let webBooking = try await customerCall(webPath, method: "POST", body: webBody)
        let webID = UUID(uuidString: webBooking["id"] as! String)!
        check(await restored.session.refreshWorkspace(), "Refresh customer request")
        check(restored.bookingsStore.pendingBookings.map(\.id) == [webID] && restored.bookingRequestsStore.hasPendingRequest, "Pending web request appears in shared Home/Notifications state")
        check(!restored.scheduleStore.availableStarts(on: webStart, minutes: 60).contains(webStart), "Pending request reserves the time")
        check(restored.scheduleStore.scheduleEntries(on: webStart).count == 1, "Pending request remains visible in the calendar")
        check(await restored.bookingSettingsStore.setAutoConfirm(true), "Enable automatic confirmation")
        check(restored.bookingsStore.pendingBookings.count == 1, "Setting does not auto-approve an existing request")
        check(await restored.bookingRequestsStore.confirm(webID), restored.session.lastError ?? "Confirm web request")
        check(restored.bookingsStore.pendingBookings.isEmpty && !restored.bookingRequestsStore.hasPendingRequest, "Approval removes action cards from both screens")
        let confirmedWeb = try await customerCall("customer/bookings/\(webID.uuidString)")
        check(confirmedWeb["status"] as? String == "scheduled", "Customer sees master's approval")
        webBody["requestId"] = UUID().uuidString
        webBody["start"] = BackendDate.string(webStart.addingTimeInterval(86400))
        let autoWeb = try await customerCall(webPath, method: "POST", body: webBody)
        check(autoWeb["status"] as? String == "scheduled", "New requests follow automatic confirmation setting")
        check(await restored.bookingSettingsStore.setAutoConfirm(false), "Return to manual confirmation")
        webBody["requestId"] = UUID().uuidString
        webBody["start"] = BackendDate.string(webStart.addingTimeInterval(2 * 86400))
        let rejectedWeb = try await customerCall(webPath, method: "POST", body: webBody)
        let rejectedID = UUID(uuidString: rejectedWeb["id"] as! String)!
        check(await restored.session.refreshWorkspace(), "Refresh another request")
        check(await restored.bookingsStore.cancelSavedAppointment(id: rejectedID), "Reject request")
        check(restored.bookingsStore.pendingBookings.isEmpty && !restored.bookingRequestsStore.hasPendingRequest, "Rejection clears pending state")
        check(restored.scheduleStore.availableStarts(on: webStart.addingTimeInterval(2 * 86400), minutes: 60).contains(webStart.addingTimeInterval(2 * 86400)), "Rejection frees time")
        customerSession.invalidateAndCancel()

        let created = await restored.bookingSettingsStore.addCustomService(named: "Кератин Swift")
        check(created != nil && restored.bookingSettingsStore.customServices == [created!], restored.session.lastError ?? "Custom service is saved")
        let custom = created!
        check(await restored.bookingSettingsStore.addCustomService(named: "кератин swift")?.id == custom.id, "Custom service names are deduplicated per master")

        let other = AppDependencies(backend: BackendClient(baseURL: url, store: TestSessionStore()))
        await other.session.restoreSession()
        check(await other.session.requestCode(phone: "+77000000003"), other.session.lastError ?? "Second login failed")
        let updatedCodes = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: URL(fileURLWithPath: codePath)))
        check(await other.session.verifyCode(updatedCodes["+77000000003"]!), other.session.lastError ?? "Second verify failed")
        check(other.clientsStore.clients.isEmpty && other.bookingsStore.bookings.isEmpty, "Another master cannot see the first master's workspace")
        check(other.bookingSettingsStore.customServices.isEmpty, "Custom services are private to their master")
        _ = await other.bookingSettingsStore.deleteCustomService(custom)
        check(await restored.session.refreshWorkspace() && restored.bookingSettingsStore.customServices == [custom], "Another master cannot delete someone else's custom service")
        check(await restored.bookingSettingsStore.deleteCustomService(custom) && restored.bookingSettingsStore.customServices.isEmpty, restored.session.lastError ?? "Owner deletes a custom service")
        check(await restored.session.refreshWorkspace() && restored.bookingSettingsStore.customServices.isEmpty, "Custom service deletion persists")
        check(!(await other.bookingsStore.cancelSavedAppointment(id: firstID)), "Another master cannot cancel the first master's appointment")
        do {
            _ = try await other.session.backend!.photoData(ProfilePhoto(id: avatar.id))
            fatalError("Another master must not download a private photo")
        } catch BackendError.server(let status, _) { check(status == 404, "Foreign photos are hidden") }

        var placesDraft = draft
        let placeA = Workplace(name: "А", city: "Алматы", address: "Абая 1")
        let placeB = Workplace(name: "Б", city: "Алматы", address: "Абая 2")
        placesDraft.photos = ProfilePhotos()
        placesDraft.workplaces = [placeA, placeB]
        placesDraft.defaultWorkplaceId = placeA.id
        placesDraft.workIntervals = (0...6).map { WorkInterval(weekday: $0, start: 600, end: 1200, workplaceId: placeA.id) }
        check(await other.profile.save(placesDraft), other.session.lastError ?? "Multiple workplaces save")
        check(await other.newAppointmentStore.saveBookings(client: client, services: [service], starts: [start], note: "", remindClient: false), other.session.lastError ?? "Address booking saves")
        check(other.bookingsStore.bookings.first?.workplace?.id == placeA.id, "Booking stores the schedule address")
        var movedDraft = other.profile.draft
        movedDraft.workIntervals = movedDraft.workIntervals?.map { var interval = $0; interval.workplaceId = placeB.id; return interval }
        let cancelledSave = Task { await other.profile.save(movedDraft) }
        for _ in 0..<100 { if other.profile.pendingAddressChange != nil { break }; try await Task.sleep(nanoseconds: 20_000_000) }
        check(other.profile.pendingAddressChange?.preview.affected.count == 1, "Preview lists affected client before mutation")
        other.profile.resolveAddressChange(false)
        check(!(await cancelledSave.value), "Cancelling address change cancels the save")
        check(other.bookingsStore.bookings.first?.workplace?.id == placeA.id, "Cancel preserves original visit address")
        let confirmedSave = Task { await other.profile.save(movedDraft) }
        for _ in 0..<100 { if other.profile.pendingAddressChange != nil { break }; try await Task.sleep(nanoseconds: 20_000_000) }
        check(other.profile.pendingAddressChange != nil, "Second attempt requires confirmation")
        other.profile.resolveAddressChange(true)
        check(await confirmedSave.value, other.session.lastError ?? "Confirmed relocation saves")
        await other.scheduleStore.loadDay(start) // Invalidated off-screen dates reload when opened.
        check(other.bookingsStore.bookings.first?.workplace?.id == placeB.id, "Confirmed relocation refreshes booking address")

        var removedPhotos = restored.profile.draft
        removedPhotos.photos = ProfilePhotos()
        check(await restored.profile.save(removedPhotos), restored.session.lastError ?? "Removing the avatar saves successfully")
        check(restored.profile.draft.photos.avatar == nil, "Removed images leave the profile")
        let reloadedAfterRemoval = AppDependencies(backend: BackendClient(baseURL: url, store: store))
        await reloadedAfterRemoval.session.restoreSession()
        check(reloadedAfterRemoval.profile.draft.photos == ProfilePhotos(), "Photo deletion survives a new app state")
        do {
            _ = try await reloadedAfterRemoval.session.backend!.photoData(ProfilePhoto(id: avatar.id))
            fatalError("Deleted photo must no longer be downloadable")
        } catch BackendError.server(let status, _) { check(status == 404, "Removed photo bytes are deleted") }

        let expiredStore = TestSessionStore()
        expiredStore.value = StoredSession(token: "expired", expiresAt: .distantPast, masterID: UUID())
        let expired = AppDependencies(backend: BackendClient(baseURL: url, store: expiredStore))
        await expired.session.restoreSession()
        check(expired.router.screen == .auth && expiredStore.value == nil, "Expired local session is removed")
        let token = store.value!.token
        check(await restored.session.signOut(), restored.session.lastError ?? "Logout failed")
        check(store.value == nil && restored.router.screen == .auth && restored.clientsStore.clients.isEmpty, "Logout clears credentials and private UI state")
        var revokedRequest = URLRequest(url: url.appendingPathComponent("workspace"))
        revokedRequest.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (_, response) = try await URLSession.shared.data(for: revokedRequest)
        check((response as? HTTPURLResponse)?.statusCode == 401, "Logout also revokes the server session")
        check(await other.session.signOut(), "Second account logout")
        print("iOS state ↔ NestJS ↔ PostgreSQL: authentication, profile, photos, clients, bookings, cancellation, breaks, closed days, restored session, tenant isolation and logout passed")
    }
}
