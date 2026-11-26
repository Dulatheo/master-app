import Combine
import Foundation

private final class ScriptedProtocol: URLProtocol {
    enum Step { case response(Int, Data), held(Int, Data), failure }
    private static let lock = NSLock()
    private static var steps: [Step] = []
    private static var captured: [URLRequest] = []
    private static var heldResponses: [() -> Void] = []
    static var hasHeldResponse: Bool { lock.lock(); defer { lock.unlock() }; return !heldResponses.isEmpty }
    static var heldCount: Int { lock.lock(); defer { lock.unlock() }; return heldResponses.count }
    /// Releases only the oldest held response; the others stay held.
    static func releaseOldestHeld() {
        lock.lock(); let reply = heldResponses.isEmpty ? nil : heldResponses.removeFirst(); lock.unlock()
        reply?()
    }
    static func releaseHeld() {
        lock.lock(); let replies = heldResponses; heldResponses = []; lock.unlock()
        replies.forEach { $0() }
    }
    private static var routes: [String: [Step]] = [:]
    static func enqueue(path: String, _ values: [Step]) { lock.lock(); defer { lock.unlock() }; routes[path, default: []] += values }
    static func enqueue(_ values: [Step]) { lock.lock(); defer { lock.unlock() }; steps += values }
    static func requests() -> [URLRequest] { lock.lock(); defer { lock.unlock() }; return captured }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.lock.lock()
        var capturedRequest = request
        if capturedRequest.httpBody == nil, let stream = capturedRequest.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            capturedRequest.httpBody = data
        }
        Self.captured.append(capturedRequest)
        let path = request.url!.path.replacingOccurrences(of: "/v1/", with: "")
        let step: Step
        if Self.routes[path]?.isEmpty == false {
            step = Self.routes[path]!.removeFirst()
        } else if request.httpMethod == "GET" && path != "home" {
            let payload: [String: Any]
            switch path {
            case "marked-days", "closed-days": payload = ["days": []]
            case "booking-page": payload = ["monthDone": 0]
            case let day where day.hasPrefix("days/"): payload = ["day": String(day.dropFirst(5)), "events": [], "closed": false]
            default: payload = ["items": []]
            }
            step = .response(200, try! JSONSerialization.data(withJSONObject: payload))
        } else {
            step = Self.steps.isEmpty ? Step.failure : Self.steps.removeFirst()
        }
        Self.lock.unlock()
        respond(step)
    }
    private func respond(_ step: Step) {
        switch step {
        case .held(let status, let data):
            Self.lock.lock()
            Self.heldResponses.append { self.respond(.response(status, data)) }
            Self.lock.unlock()
        case .failure:
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
        case .response(let status, let data):
            client?.urlProtocol(self, didReceive: HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                headerFields: ["Content-Type": "application/json"])!, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        }
    }
    override func stopLoading() {}
}

@MainActor
private final class MemorySession: SessionStore {
    var value: StoredSession?
    func read() throws -> StoredSession? { value }
    func write(_ session: StoredSession) throws { value = session }
    func clear() throws { value = nil }
}

private final class RefreshCounter {
    var count = 0
}

@main
struct BackendTransportTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }
    @MainActor
    static func main() async throws {
        let url = URL(string: "http://127.0.0.1:39999/v1")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedProtocol.self]
        let session = URLSession(configuration: configuration)
        for address in ["http://MacBook-Pro-Dulat.local:3000/v1", "http://192.168.1.10:3000/v1", "http://10.0.0.2:3000/v1",
                        "http://example.com/v1", "http://8.8.8.8/v1", "http://172.32.1.2/v1", "http://192.168.1.10.example.com/v1"] {
            let external = BackendClient(baseURL: URL(string: address), session: session, store: MemorySession())
            do {
                let _: EmptyResponse = try await external.send("auth/request-code", method: "POST", body: ["phone": "+77000000001"], authenticated: false)
                fatalError("HTTP outside loopback must remain disallowed")
            } catch BackendError.configuration { }
        }
        let store = MemorySession()
        let masterID = UUID()
        store.value = StoredSession(token: String(repeating: "a", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: masterID)
        let api = BackendClient(baseURL: url, session: session, store: store)
        let state = AppDependencies(backend: api)
        let id = UUID()
        let contact: [String: Any] = ["id": id.uuidString, "name": "Retry client", "phone": "+77000000003", "note": ""]
        func home() throws -> Data {
            try JSONSerialization.data(withJSONObject: ["master": ["id": masterID.uuidString, "phone": "+77000000001", "profileComplete": false, "profile": [:]] as [String: Any],
                "events": [], "closed": false, "day": BackendDate.day(Date())])
        }
        ScriptedProtocol.enqueue([.failure])
        await state.session.restoreSession()
        check(state.session.isRestoringSession && state.session.startupError != nil && store.value != nil, "An offline startup preserves the session and offers retry")
        ScriptedProtocol.enqueue(path: "marked-days", [.failure])
        ScriptedProtocol.enqueue(path: "booking-requests", [.failure])
        ScriptedProtocol.enqueue([.response(200, try home())])
        await state.session.restoreSession()
        check(!state.session.isRestoringSession && state.clientsStore.clients.isEmpty && state.session.startupError == nil, "Home opens without waiting for optional startup requests")
        // Let optional startup failures finish before the mutation assertions.
        try await Task.sleep(nanoseconds: 100_000_000)

        ScriptedProtocol.enqueue([.failure])
        check(!(await state.clientsStore.create(id: id, name: "Retry client", phone: "+77000000003", note: "")), "Transport failure is not shown as saved")
        check(state.clientsStore.clients.isEmpty, "Failed writes do not optimistically enter the roster")
        let created = try JSONSerialization.data(withJSONObject: ["id": id.uuidString])
        ScriptedProtocol.enqueue([.response(201, created), .failure])
        check(await state.clientsStore.create(id: id, name: "Retry client", phone: "+77000000003", note: ""), "Confirmed write succeeds even if the following refresh fails")
        check(state.clientsStore.clients.count == 1 && state.session.syncWarning != nil, "Confirmed data stays visible with a refresh warning")
        let writes = ScriptedProtocol.requests().filter { $0.httpMethod == "POST" && $0.url?.lastPathComponent == "clients" }
        check(writes.count == 2, "Exactly two attempts were made")
        let first = try JSONSerialization.jsonObject(with: writes[0].httpBody!) as! [String: Any]
        let second = try JSONSerialization.jsonObject(with: writes[1].httpBody!) as! [String: Any]
        check(first["requestId"] as? String == second["requestId"] as? String, "Unchanged retries reuse their idempotency key")
        ScriptedProtocol.enqueue([.response(200, try home())])
        check(await state.session.refreshWorkspace(), "Manual refresh succeeds")
        check(state.session.syncWarning == nil && state.clientsStore.clients.count == 1, "Refresh clears the warning without duplicate clients")

        ScriptedProtocol.enqueue([.response(409, Data(#"{"message":"Conflict"}"#.utf8))])
        check(!(await state.clientsStore.create(id: UUID(), name: "Rejected", phone: "+77000000004", note: "")), "Server conflicts are surfaced")
        check(state.clientsStore.clients.count == 1, "Rejected writes do not alter existing data")
        let unblocked = try JSONSerialization.data(withJSONObject: ["items": [contact]])
        var blockedContact = contact
        blockedContact["blocked"] = true
        let blocked = try JSONSerialization.data(withJSONObject: ["items": [blockedContact]])
        ScriptedProtocol.enqueue(path: "clients", [.response(200, unblocked)])
        await state.clientsStore.load()
        check(state.clientsStore.clients.count == 1, "A picker can load clients without opening the Clients tab")

        ScriptedProtocol.enqueue(path: "clients", [.held(200, unblocked), .response(200, blocked)])
        let oldRead = Task { await state.clientsStore.load() }
        for _ in 0..<100 {
            if ScriptedProtocol.hasHeldResponse { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        check(ScriptedProtocol.hasHeldResponse, "The old response is held before the state changes")
        ScriptedProtocol.enqueue([.response(200, Data(#"{"ok":true}"#.utf8)), .response(200, try home())])
        check(await state.clientsStore.setBlocked(state.clientsStore.clients[0], true), "Block succeeds while an old client read is delayed")
        ScriptedProtocol.releaseHeld()
        await oldRead.value
        check(state.clientsStore.clients[0].blocked, "The delayed pre-write read cannot undo the block")

        for offset in 1...8 { await state.scheduleStore.loadDay(BookingCalendar.calendar.date(byAdding: .day, value: offset, to: Date())!) }
        let beforeSave = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "clients", [.response(200, blocked)])
        ScriptedProtocol.enqueue([.response(200, Data(#"{"ok":true}"#.utf8)), .response(200, try home())])
        check(await state.clientsStore.setBlocked(state.clientsStore.clients[0], true), "Save after browsing many dates")
        let refreshedDays = ScriptedProtocol.requests().dropFirst(beforeSave).filter { $0.url!.path.contains("/days/") }
        check(refreshedDays.count == 1, "A save refreshes the visible day, not all visited dates")

        // Promotions go through the same request rules. This block comes before the session
        // expires: a signed-out session cannot sign in again in this test.
        func promo(_ name: String, _ id: UUID = UUID(), from: String = "2026-05-01", to: String = "2026-05-31", stopped: Bool = false) -> [String: Any] {
            ["id": id.uuidString, "name": name, "kind": "percent", "value": 10, "startsOn": from, "endsOn": to, "stopped": stopped]
        }
        func promoPage(_ items: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["items": items, "today": "2026-05-10"] as [String: Any])
        }
        func promoData(_ item: [String: Any]) throws -> Data { try JSONSerialization.data(withJSONObject: item) }
        func promoRequests(since count: Int) -> [URLRequest] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.contains("/promotions") }
        }
        func awaitHeld() async throws {
            for _ in 0..<100 {
                if ScriptedProtocol.hasHeldResponse { break }
                try await Task.sleep(nanoseconds: 10_000_000)
            }
            check(ScriptedProtocol.hasHeldResponse, "The old response is held before the state changes")
        }
        func body(_ request: URLRequest) throws -> [String: Any] {
            try JSONSerialization.jsonObject(with: request.httpBody!) as! [String: Any]
        }
        let promotions = state.promotionsStore
        let activeID = UUID(), plannedID = UUID()
        let active = promo("Active", activeID), planned = promo("Planned", plannedID, from: "2026-06-01", to: "2026-06-30")

        // A load sets the list and the master's today.
        ScriptedProtocol.enqueue(path: "promotions", [.response(200, try promoPage([active, planned]))])
        await promotions.load()
        check(promotions.promotions.count == 2 && promotions.today == "2026-05-10" && promotions.activeCount == 1, "A promotions read sets the list, today and the active count")
        check(state.session.lastError == nil, "A successful promotions read shows no error")

        // A newer read of the same path wins over an older, slower one.
        ScriptedProtocol.enqueue(path: "promotions", [.held(200, try promoPage([active])), .response(200, try promoPage([active, planned]))])
        let olderRead = Task { await promotions.load() }
        try await awaitHeld()
        await promotions.load()
        ScriptedProtocol.releaseHeld()
        await olderRead.value
        check(promotions.promotions.count == 2 && state.session.lastError == nil, "An older promotions read does not replace a newer one, silently")

        // A read in flight when a save lands is read again, and never undoes the save.
        let newID = UUID()
        let newPromotion = promo("New", newID, from: "2026-07-01", to: "2026-07-31")
        ScriptedProtocol.enqueue(path: "promotions", [.held(200, try promoPage([active, planned]))])
        let beforeOverlap = ScriptedProtocol.requests().count
        let staleRead = Task { await promotions.load() }
        try await awaitHeld()
        ScriptedProtocol.enqueue([.response(201, try promoData(newPromotion))])
        check(await promotions.save(id: nil, PromotionInput(name: "New", kind: "percent", value: 10, startsOn: "2026-07-01", endsOn: "2026-07-31")), "A save succeeds while a read is delayed")
        ScriptedProtocol.enqueue(path: "promotions", [.response(200, try promoPage([active, planned, newPromotion]))])
        ScriptedProtocol.releaseHeld()
        await staleRead.value
        check(promotions.promotions.contains { $0.id == newID } && promotions.promotions.count == 3, "A delayed pre-save read cannot undo the save")
        check(promoRequests(since: beforeOverlap).filter { $0.httpMethod == "GET" }.count == 2, "The read made stale by a save is sent again")

        // Paths, methods and bodies; no refresh of Home or anything else afterwards.
        func sentOnce(_ since: Int, _ method: String, _ path: String) -> URLRequest {
            let sent = promoRequests(since: since)
            check(sent.count == 1 && sent[0].httpMethod == method && sent[0].url!.path.hasSuffix("/v1/" + path), "\(method) \(path) is the only promotions request")
            check(!ScriptedProtocol.requests().dropFirst(since).contains { $0.url!.path.hasSuffix("/home") }, "A promotion save does not refresh Home")
            return sent[0]
        }
        func sameFields(_ request: URLRequest, _ name: String, _ start: String, _ end: String) throws {
            let fields = try body(request)
            check(fields["name"] as? String == name && fields["kind"] as? String == "percent" && fields["value"] as? Int == 10
                  && fields["startsOn"] as? String == start && fields["endsOn"] as? String == end && fields.count == 5, "The request body is the promotion input")
        }
        let input = PromotionInput(name: "Summer", kind: "percent", value: 10, startsOn: "2026-08-01", endsOn: "2026-08-31")
        let summerID = UUID()
        var sent = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(201, try promoData(promo("Summer", summerID, from: "2026-08-01", to: "2026-08-31")))])
        check(await promotions.save(id: nil, input), "Create succeeds")
        try sameFields(sentOnce(sent, "POST", "promotions"), "Summer", "2026-08-01", "2026-08-31")
        check(promotions.promotions.last?.id == summerID, "A created promotion is appended")
        sent = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, try promoData(promo("Summer", summerID, from: "2026-08-01", to: "2026-08-31")))])
        check(await promotions.save(id: summerID, input), "Edit succeeds")
        try sameFields(sentOnce(sent, "PUT", "promotions/\(summerID.uuidString)"), "Summer", "2026-08-01", "2026-08-31")
        check(promotions.promotions.filter { $0.id == summerID }.count == 1, "An edited promotion is not duplicated")
        sent = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, try promoData(promo("Summer", summerID, from: "2026-08-01", to: "2026-08-31", stopped: true)))])
        check(await promotions.stop(summerID), "Stop succeeds")
        let stopRequest = sentOnce(sent, "PUT", "promotions/\(summerID.uuidString)/stop")
        check(try body(stopRequest).isEmpty, "Stop sends an empty object")
        check(promotions.promotions.first { $0.id == summerID }?.stopped == true, "A stop replaces the promotion with the server's copy")
        sent = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, Data(#"{"ok":true}"#.utf8))])
        check(await promotions.delete(summerID), "Delete succeeds")
        let deleteRequest = sentOnce(sent, "DELETE", "promotions/\(summerID.uuidString)")
        check(deleteRequest.httpBody?.isEmpty ?? true, "Delete sends no body")
        check(!promotions.promotions.contains { $0.id == summerID }, "A deleted promotion leaves the list")

        // A save made while another one runs is refused without a request.
        let rosterClient = state.clientsStore.clients[0]
        ScriptedProtocol.enqueue(path: "clients", [.response(200, blocked)])
        ScriptedProtocol.enqueue([.held(200, Data(#"{"ok":true}"#.utf8)), .response(200, try home())])
        let holdingSave = Task { await state.clientsStore.setBlocked(rosterClient, true) }
        try await awaitHeld()
        sent = ScriptedProtocol.requests().count
        check(!(await promotions.save(id: nil, input)), "A promotion save is refused while another save runs")
        check(promoRequests(since: sent).isEmpty, "A refused promotion save sends nothing")
        ScriptedProtocol.releaseHeld()
        check(await holdingSave.value, "The running save finishes")

        // A failed write is reported and changes nothing.
        let listBefore = promotions.promotions
        ScriptedProtocol.enqueue([.failure])
        check(!(await promotions.save(id: nil, input)), "A failed promotion save reports failure")
        check(state.session.lastError != nil && promotions.promotions == listBefore, "A failed promotion save shows the error and keeps the list")

        // A promotions read held across the session expiry is dropped.
        ScriptedProtocol.enqueue(path: "promotions", [.held(200, try promoPage([active, planned]))])
        let expiringPromotionsRead = Task { await promotions.load() }
        try await awaitHeld()
        check(!promotions.promotions.isEmpty, "Promotions are loaded before the session expires")

        ScriptedProtocol.enqueue(path: "clients", [.held(200, blocked)])
        func clientReads() -> Int {
            ScriptedProtocol.requests().filter { $0.url!.path.hasSuffix("/clients") && $0.httpMethod == "GET" }.count
        }
        let clientReadsBefore = clientReads()
        let previousSessionRead = Task { await state.clientsStore.load() }
        // The promotions response is already held, so wait for this read's own request instead.
        for _ in 0..<100 {
            if clientReads() > clientReadsBefore { break }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        check(clientReads() == clientReadsBefore + 1, "The old clients request is sent before the state changes")
        // The request is recorded just before its response is parked as held.
        try await Task.sleep(nanoseconds: 50_000_000)
        ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await state.session.refreshWorkspace()), "Expired server session is detected")
        ScriptedProtocol.releaseHeld()
        await previousSessionRead.value
        await expiringPromotionsRead.value
        check(store.value == nil && state.router.screen == .auth && state.clientsStore.clients.isEmpty, "Expired credentials and private state stay cleared after delayed responses")
        check(promotions.promotions.isEmpty, "A promotions read that arrives after sign-out does not repopulate the list")

        // History is read on three paths with different error rules: the History screen (any error
        // is shown, nothing else happens), a workspace refresh (401 signs out, other errors warn)
        // and the refresh after a save (a failure only warns). Each case group has its own signed-in
        // set of dependencies, because a 401 signs one out for good.
        let historyOK = Data(#"{"ok":true}"#.utf8)
        func historyEvent(_ id: UUID, status: String = "completed") -> [String: Any] {
            let start = Date().addingTimeInterval(-3 * 3600)
            return ["id": id.uuidString, "kind": "booking", "clientName": "Client", "clientPhone": "+77000000003",
                    "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(3600)),
                    "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 60, "priceMinor": 500_000]] as [[String: Any]],
                    "note": "", "remindClient": false, "status": status]
        }
        func historyPage(_ events: [[String: Any]], cursor: String? = nil, month: Int = 3, done: Int = 2, cancelled: Int = 1, revenue: Int = 1_000_000) throws -> Data {
            var page: [String: Any] = ["items": events, "monthDone": month, "stats": ["done": done, "cancelled": cancelled, "revenue": revenue]]
            if let cursor { page["nextCursor"] = cursor }
            return try JSONSerialization.data(withJSONObject: page)
        }
        func historyQueries(since count: Int) -> [String] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/history") }.map { $0.url!.query ?? "" }
        }
        func homeReads(since count: Int) -> Int {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/home") }.count
        }
        func signedInState() async throws -> (state: AppDependencies, memory: MemorySession) {
            let memory = MemorySession()
            memory.value = StoredSession(token: String(repeating: "c", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: masterID)
            let fresh = AppDependencies(backend: BackendClient(baseURL: url, session: session, store: memory))
            ScriptedProtocol.enqueue([.response(200, try home())])
            await fresh.session.restoreSession()
            try await Task.sleep(nanoseconds: 100_000_000)
            check(!fresh.session.isRestoringSession && fresh.router.screen == .registration && fresh.session.lastError == nil, "A signed-in state is ready for the history cases")
            return (fresh, memory)
        }
        /// A save that refreshes Home and the open screens afterwards; [history] answers the history re-read, if any.
        func refreshingSave(_ target: AppDependencies, history response: ScriptedProtocol.Step? = nil) async throws -> Bool {
            ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
            if let response { ScriptedProtocol.enqueue(path: "history", [response]) }
            return await target.scheduleStore.saveDayClosed(Date(), closed: true)
        }
        func loadFirstHistoryPage(_ target: AppDependencies, _ ids: [UUID], cursor: String? = nil, done: Int = 2) async throws {
            ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage(ids.map { historyEvent($0) }, cursor: cursor, done: done))])
            await target.historyStore.load()
            check(target.historyStore.ids == ids && target.historyStore.isLoaded, "History is loaded before the refresh cases")
        }
        let h1 = UUID(), h2 = UUID(), h3 = UUID(), h4 = UUID()
        let firstPageQuery = "period=month&filter=all&limit=20"

        // Direct loads: the History screen.
        let (direct, directMemory) = try await signedInState()
        let directStore = direct.historyStore
        var historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h1), historyEvent(h2, status: "cancelled")], cursor: "CUR1", month: 7))])
        await directStore.load(period: .month, filter: .all)
        check(historyQueries(since: historyMark) == [firstPageQuery], "The first history page is requested for the month, all visits, 20 rows, no cursor")
        check(directStore.ids == [h1, h2] && directStore.cursor == "CUR1" && directStore.stats.done == 2 && directStore.stats.revenue == 1_000_000
              && directStore.isLoaded && !directStore.isLoading, "A history load sets the ids, cursor, totals and loaded flag")
        check(direct.bookingsStore.monthDone == 7 && direct.bookingsStore.bookings.contains { $0.id == h1 } && direct.bookingsStore.cancelledAppointmentIDs == [h2] && direct.session.lastError == nil,
              "A page puts its bookings and statuses into the shared list and sets the month's count")

        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h2, status: "cancelled"), historyEvent(h3)], cursor: nil, month: 7))])
        await directStore.load(more: true)
        check(historyQueries(since: historyMark) == [firstPageQuery + "&cursor=CUR1"], "The next page carries the cursor as the server gave it")
        check(directStore.ids == [h1, h2, h3] && directStore.cursor == nil, "More appends each id once, in server order")
        await directStore.load(more: true)
        check(historyQueries(since: historyMark).count == 1, "Nothing is requested after the last page")

        ScriptedProtocol.enqueue(path: "history", [.held(200, try historyPage([historyEvent(h1)], cursor: "CUR2"))])
        let weekLoad = Task { await directStore.load(period: .week, filter: .all) }
        try await awaitHeld()
        check(directStore.ids.isEmpty && directStore.cursor == nil && directStore.isLoading, "A new period empties the list while it loads")
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h3)], cursor: nil, month: 8))])
        await directStore.load(period: .month, filter: .all)
        ScriptedProtocol.releaseHeld()
        await weekLoad.value
        check(directStore.ids == [h3] && directStore.cursor == nil && !directStore.isLoading && direct.bookingsStore.monthDone == 8 && direct.session.lastError == nil,
              "An older load that answers after a newer one changes nothing and shows no error")

        // Load more is refused while a load runs, even though a next cursor exists. A reload with
        // the same period and filter keeps the cursor, so only the loading guard stops the request.
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h3)], cursor: "CUR3", month: 8))])
        await directStore.load()
        check(directStore.ids == [h3] && directStore.cursor == "CUR3", "A next cursor is held before the guard case")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "history", [.held(200, try historyPage([historyEvent(h3)], cursor: "CUR4", month: 8))])
        let reload = Task { await directStore.load() }
        try await awaitHeld()
        check(directStore.ids == [h3] && directStore.cursor == "CUR3" && directStore.isLoading, "A reload with the same period and filter keeps the rows and the cursor")
        await directStore.load(more: true)
        check(historyQueries(since: historyMark) == [firstPageQuery], "No further page is requested while a load runs, although a cursor exists")
        ScriptedProtocol.releaseHeld()
        await reload.value
        check(directStore.ids == [h3] && directStore.cursor == "CUR4" && !directStore.isLoading, "The held reload finishes alone")

        // A no-show comes through the page bridge into the shared booking list and its no-show set.
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h3), historyEvent(h4, status: "no_show")], cursor: nil, month: 8))])
        await directStore.load()
        check(directStore.ids == [h3, h4] && direct.bookingsStore.bookings.contains { $0.id == h4 } && direct.bookingsStore.noShowAppointmentIDs == [h4]
              && direct.bookingsStore.cancelledAppointmentIDs == [h2], "A no-show page event is upserted and joins the no-show set only")

        ScriptedProtocol.enqueue(path: "history", [.response(500, Data(#"{"message":"Boom"}"#.utf8))])
        await directStore.load()
        check(direct.session.lastError == "Boom" && directStore.ids == [h3, h4] && !directStore.isLoading && direct.session.syncWarning == nil,
              "A failed history load shows the error, keeps the rows and sets no sync warning")
        let screenBeforeExpiry = direct.router.screen
        ScriptedProtocol.enqueue(path: "history", [.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        await directStore.load()
        check(direct.session.lastError == "Expired" && direct.session.syncWarning == nil && direct.router.screen == screenBeforeExpiry && directMemory.value != nil && directStore.ids == [h3, h4],
              "A 401 on a history load shows the error and does not sign out")

        // Workspace refresh (pull to refresh, retry, returning to the app).
        let (workspace, _) = try await signedInState()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, try home())])
        check(await workspace.session.refreshWorkspace(), "A workspace refresh succeeds")
        check(historyQueries(since: historyMark).isEmpty, "A workspace refresh before any history load does not read history")

        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h1), historyEvent(h2)], cursor: "CUR1")),
                                                   .response(200, try historyPage([historyEvent(h2), historyEvent(h3)], cursor: nil))])
        await workspace.historyStore.load(period: .week, filter: .done)
        await workspace.historyStore.load(more: true)
        check(workspace.historyStore.ids == [h1, h2, h3], "Two history pages are loaded")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, try home())])
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h3)], cursor: "CUR9", month: 5, done: 1, cancelled: 0, revenue: 100))])
        check(await workspace.session.refreshWorkspace(), "A workspace refresh with history loaded succeeds")
        check(historyQueries(since: historyMark) == ["period=week&filter=done&limit=20"], "The refresh re-reads only the first page of the current period and filter")
        check(ScriptedProtocol.requests().dropFirst(historyMark).last?.url?.path.hasSuffix("/history") == true, "History is the last read of a workspace refresh")
        check(workspace.historyStore.ids == [h3] && workspace.historyStore.cursor == "CUR9" && workspace.bookingsStore.monthDone == 5 && workspace.session.lastError == nil,
              "The refresh collapses the paged list to the first page")

        let (expired, expiredMemory) = try await signedInState()
        try await loadFirstHistoryPage(expired, [h1], cursor: "CUR1")
        ScriptedProtocol.enqueue([.response(200, try home())])
        ScriptedProtocol.enqueue(path: "history", [.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await expired.session.refreshWorkspace()), "A 401 on the history re-read fails the workspace refresh")
        check(expiredMemory.value == nil && expired.router.screen == .auth && expired.session.lastError == L("backend.sessionExpired"), "A 401 on the history re-read signs the master out")
        check(expired.historyStore.ids.isEmpty && expired.historyStore.cursor == nil && !expired.historyStore.isLoading && !expired.historyStore.isLoaded
              && expired.historyStore.stats.done == 2, "Sign-out empties history and keeps its totals")

        let (failing, _) = try await signedInState()
        try await loadFirstHistoryPage(failing, [h1, h2])
        ScriptedProtocol.enqueue([.response(200, try home())])
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, Data(#"{"bookingPage":{"slug":"m-eleven","enabled":true,"autoConfirm":true},"monthDone":11}"#.utf8))])
        ScriptedProtocol.enqueue(path: "history", [.response(500, Data(#"{"message":"Boom"}"#.utf8))])
        check(!(await failing.session.refreshWorkspace()), "A failed history re-read fails the workspace refresh")
        check(failing.session.lastError == "Boom" && failing.session.syncWarning == "Boom" && failing.router.screen == .registration, "Another history error shows the error and the sync warning, without signing out")
        check(failing.historyStore.ids == [h1, h2] && failing.bookingsStore.monthDone == 11, "History is not applied, while the reads before it are")
        check(failing.bookingSettingsStore.bookingPage?.slug == "m-eleven" && failing.bookingSettingsStore.bookingPage?.autoConfirm == true,
              "The booking page stays applied when a later read fails")

        // A screen load in flight when a workspace refresh re-reads history is dropped.
        let (racing, _) = try await signedInState()
        try await loadFirstHistoryPage(racing, [h1])
        ScriptedProtocol.enqueue(path: "history", [.held(200, try historyPage([historyEvent(h2)], cursor: "STALE")),
                                                   .response(200, try historyPage([historyEvent(h3)], cursor: nil, month: 6))])
        let racingLoad = Task { await racing.historyStore.load() }
        try await awaitHeld()
        ScriptedProtocol.enqueue([.response(200, try home())])
        check(await racing.session.refreshWorkspace(), "A workspace refresh succeeds while a history load is in flight")
        ScriptedProtocol.releaseHeld()
        await racingLoad.value
        check(racing.historyStore.ids == [h3] && racing.historyStore.cursor == nil && !racing.historyStore.isLoading && racing.session.lastError == nil,
              "The load that was in flight is dropped in favor of the refresh")

        // Refresh after a save: only saves that reload (here a closed day) read history again.
        let (saving, savingMemory) = try await signedInState()
        historyMark = ScriptedProtocol.requests().count
        check(try await refreshingSave(saving), "A save succeeds")
        check(historyQueries(since: historyMark).isEmpty && homeReads(since: historyMark) == 1, "A refreshing save before any history load does not read history")

        try await loadFirstHistoryPage(saving, [h1, h2], cursor: "CUR1")
        ScriptedProtocol.enqueue(path: "history", [.response(200, try historyPage([historyEvent(h3)], cursor: nil))])
        await saving.historyStore.load(more: true)
        check(saving.historyStore.ids == [h1, h2, h3], "Two history pages are loaded before the save")
        historyMark = ScriptedProtocol.requests().count
        let refreshedPage = try historyPage([historyEvent(h3)], cursor: "CUR5", month: 9, done: 5)
        check(try await refreshingSave(saving, history: .response(200, refreshedPage)), "A save succeeds with history loaded")
        check(historyQueries(since: historyMark) == [firstPageQuery], "A refreshing save re-reads the first page of history once")
        check(saving.historyStore.ids == [h3] && saving.historyStore.cursor == "CUR5" && saving.bookingsStore.monthDone == 9 && saving.session.syncWarning == nil, "The re-read collapses the paged list")

        // Saves that do not reload send no history read and no Home read.
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await saving.bookingsStore.saveBookingNote(id: UUID(), note: "Note"), "A booking note saves")
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": UUID().uuidString, "name": "Wax"]))])
        check(await saving.bookingSettingsStore.addCustomService(named: "Wax") != nil, "A custom service saves")
        ScriptedProtocol.enqueue([.response(201, try promoData(promo("History")))])
        check(await saving.promotionsStore.save(id: nil, PromotionInput(name: "History", kind: "percent", value: 10, startsOn: "2026-05-01", endsOn: "2026-05-31")), "A promotion saves")
        check(historyQueries(since: historyMark).isEmpty && homeReads(since: historyMark) == 0, "Saves that do not reload read neither history nor Home")

        // Sign-out empties history and keeps the totals.
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await saving.session.signOut(), "Sign-out succeeds")
        check(savingMemory.value == nil && saving.historyStore.ids.isEmpty && saving.historyStore.cursor == nil && !saving.historyStore.isLoading
              && !saving.historyStore.isLoaded && saving.historyStore.stats.done == 5, "Sign-out empties history, stops refreshing it and keeps the totals")

        // A failed history re-read after a save only warns; the save still counts.
        let (warned, _) = try await signedInState()
        try await loadFirstHistoryPage(warned, [h1])
        check(try await refreshingSave(warned, history: .response(500, Data(#"{"message":"Boom"}"#.utf8))), "A save still succeeds when the history re-read fails")
        check(warned.session.syncWarning == L("backend.savedRefreshFailed") && warned.session.lastError == nil && warned.historyStore.ids == [h1], "A failed re-read after a save sets only the sync warning")

        let (warnedExpired, warnedExpiredMemory) = try await signedInState()
        try await loadFirstHistoryPage(warnedExpired, [h1])
        check(try await refreshingSave(warnedExpired, history: .response(401, Data(#"{"message":"Expired"}"#.utf8))), "A save still succeeds when the history re-read answers 401")
        check(warnedExpired.session.syncWarning == L("backend.savedRefreshFailed") && warnedExpired.session.lastError == nil && warnedExpired.router.screen == .registration
              && warnedExpiredMemory.value != nil && warnedExpired.historyStore.ids == [h1], "A 401 on the re-read after a save only warns and does not sign out")

        // The mock session never reads history.
        let mockHistory = AppDependencies()
        historyMark = ScriptedProtocol.requests().count
        await mockHistory.historyStore.load(period: .week, filter: .done)
        check(ScriptedProtocol.requests().count == historyMark && !mockHistory.historyStore.isLoading && !mockHistory.historyStore.isLoaded, "The mock session sends no history request")

        // Booking settings: the page and the master's custom services go through the same request rules.
        let boom = Data(#"{"message":"Boom"}"#.utf8)
        func pageJSON(_ slug: String, autoConfirm: Bool = false, month: Int) -> Data {
            Data(#"{"bookingPage":{"slug":"\#(slug)","enabled":true,"autoConfirm":\#(autoConfirm)},"monthDone":\#(month)}"#.utf8)
        }
        func bookingPageRequests(since count: Int, _ method: String) -> [URLRequest] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/booking-page") && $0.httpMethod == method }
        }

        // A screen read that a save overlaps is sent again after the save, and its fresh page is applied.
        let (retry, _) = try await signedInState()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "booking-page", [.held(200, pageJSON("m-stale", month: 1)),
                                                        .response(200, Data(#"{"slug":"m-put","enabled":true,"autoConfirm":true}"#.utf8)),
                                                        .response(200, pageJSON("m-fresh", autoConfirm: true, month: 13))])
        let heldPageLoad = Task { await retry.bookingSettingsStore.loadPage() }
        try await awaitHeld()
        check(await retry.bookingSettingsStore.setAutoConfirm(true), "A toggle saves while a page read is in flight")
        ScriptedProtocol.releaseHeld()
        await heldPageLoad.value
        let pagePuts = bookingPageRequests(since: historyMark, "PUT")
        check(pagePuts.count == 1, "A toggle sends one PUT")
        check(try body(pagePuts[0]) as NSDictionary == ["autoConfirm": true] as NSDictionary, "A toggle sends exactly one key")
        check(bookingPageRequests(since: historyMark, "GET").count == 2, "The overlapped page read is sent again after the save")
        check(retry.bookingSettingsStore.bookingPage?.slug == "m-fresh" && retry.bookingsStore.monthDone == 13 && retry.session.lastError == nil, "The fresh page and the month's count are applied, with no error")
        check(homeReads(since: historyMark) == 0, "A booking page save does not read Home")

        // A newer read of the page wins over an older, slower one.
        ScriptedProtocol.enqueue(path: "booking-page", [.held(200, pageJSON("m-old", month: 2)), .response(200, pageJSON("m-new", month: 3))])
        let olderPageLoad = Task { await retry.bookingSettingsStore.loadPage() }
        try await awaitHeld()
        await retry.bookingSettingsStore.loadPage()
        ScriptedProtocol.releaseHeld()
        await olderPageLoad.value
        check(retry.bookingSettingsStore.bookingPage?.slug == "m-new" && retry.bookingsStore.monthDone == 3 && retry.session.lastError == nil, "An older page read that answers late changes nothing")

        // Each toggle sends only its own key, and the page in the response replaces the whole page.
        func savedToggle(_ field: String, _ value: Bool, response: String, _ save: (Bool) async -> Bool) async throws -> BackendBookingPage? {
            historyMark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue(path: "booking-page", [.response(200, Data(response.utf8))])
            check(await save(value), "The \(field) toggle saves")
            let puts = bookingPageRequests(since: historyMark, "PUT")
            check(puts.count == 1, "The \(field) toggle sends one PUT")
            check(try body(puts[0]) as NSDictionary == [field: value] as NSDictionary, "The \(field) toggle sends only its own key")
            return retry.bookingSettingsStore.bookingPage
        }
        let enabledPage = try await savedToggle("enabled", false, response: #"{"slug":"m-new","enabled":false,"autoConfirm":true}"#) { await retry.bookingSettingsStore.setEnabled($0) }
        check(enabledPage?.enabled == false && enabledPage?.autoConfirm == true, "The enabled response is applied")
        let confirmPage = try await savedToggle("autoConfirm", false, response: #"{"slug":"m-new","enabled":false,"autoConfirm":false}"#) { await retry.bookingSettingsStore.setAutoConfirm($0) }
        check(confirmPage?.autoConfirm == false && confirmPage?.clientsOnly == nil, "The autoConfirm response is applied")
        let clientsPage = try await savedToggle("clientsOnly", true, response: #"{"slug":"m-new","enabled":false,"autoConfirm":false,"clientsOnly":true}"#) { await retry.bookingSettingsStore.setClientsOnly($0) }
        check(clientsPage?.clientsOnly == true && clientsPage?.slug == "m-new", "The clientsOnly response is applied")

        // A save that runs blocks another: nothing is sent and nothing changes.
        historyMark = ScriptedProtocol.requests().count
        let blockingSave = Task { await retry.session.write { try await Task.sleep(nanoseconds: 300_000_000) } }
        for _ in 0..<100 where !retry.session.isBusy { try await Task.sleep(nanoseconds: 5_000_000) }
        check(retry.session.isBusy, "A save holds the busy lock")
        let busyToggle = await retry.bookingSettingsStore.setEnabled(true)
        let busyAdd = await retry.bookingSettingsStore.addCustomService(named: "Busy")
        check(!busyToggle && busyAdd == nil && retry.bookingSettingsStore.bookingPage?.enabled == false && retry.bookingSettingsStore.customServices.isEmpty,
              "A toggle and a custom service are refused while a save runs")
        _ = await blockingSave.value
        check(bookingPageRequests(since: historyMark, "PUT").isEmpty
              && !ScriptedProtocol.requests().dropFirst(historyMark).contains { $0.url!.path.hasSuffix("/custom-services") }, "A refused save sends no request")

        // A failed toggle keeps the page and reports on the state that ran it, not on a copy.
        let editorCopy = AppDependencies(backend: retry.session.backend)
        ScriptedProtocol.enqueue(path: "booking-page", [.response(500, boom)])
        check(!(await retry.bookingSettingsStore.setClientsOnly(true)), "A failed toggle returns false")
        check(retry.bookingSettingsStore.bookingPage?.slug == "m-new" && retry.session.lastError == "Boom" && editorCopy.session.lastError == nil, "A failed toggle keeps the page and sets the error on its own state")
        // A different message proves the read itself reported, not the earlier failed save.
        ScriptedProtocol.enqueue(path: "booking-page", [.response(500, Data(#"{"message":"Page read failed"}"#.utf8))])
        await retry.bookingSettingsStore.loadPage()
        check(retry.session.lastError == "Page read failed" && retry.router.screen == .registration, "A failed page read shows its own error and does not sign out")

        // Workspace refresh: a failure before the page is applied keeps the previous page.
        let (refreshing, _) = try await signedInState()
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-a", month: 4))])
        await refreshing.bookingSettingsStore.loadPage()
        ScriptedProtocol.enqueue([.response(200, try home())])
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-b", month: 9))])
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(500, boom)])
        check(!(await refreshing.session.refreshWorkspace()), "A failed booking-requests read fails the workspace refresh")
        check(refreshing.bookingSettingsStore.bookingPage?.slug == "m-a" && refreshing.bookingsStore.monthDone == 4 && refreshing.session.lastError == "Boom" && refreshing.session.syncWarning == "Boom",
              "The previous page stays and the error is shown")

        // Refresh after a save: only a warning, and the page follows the same rule.
        let (afterSave, _) = try await signedInState()
        try await loadFirstHistoryPage(afterSave, [h1])
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-b", month: 6))])
        check(try await refreshingSave(afterSave, history: .response(500, boom)), "A save succeeds when the history re-read fails")
        check(afterSave.bookingSettingsStore.bookingPage?.slug == "m-b" && afterSave.bookingsStore.monthDone == 6 && afterSave.session.syncWarning == L("backend.savedRefreshFailed") && afterSave.session.lastError == nil,
              "The page read before a failed history re-read stays applied")
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-c", month: 8))])
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(500, boom)])
        check(try await refreshingSave(afterSave), "A save succeeds when the booking-requests re-read fails")
        check(afterSave.bookingSettingsStore.bookingPage?.slug == "m-b" && afterSave.bookingsStore.monthDone == 6 && afterSave.session.lastError == nil, "A failed re-read before the page keeps the previous page")

        // A 401 on a toggle signs the master out.
        let (expiredToggle, expiredToggleMemory) = try await signedInState()
        ScriptedProtocol.enqueue(path: "booking-page", [.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await expiredToggle.bookingSettingsStore.setEnabled(false)), "A toggle fails on 401")
        check(expiredToggleMemory.value == nil && expiredToggle.router.screen == .auth && expiredToggle.session.lastError == L("backend.sessionExpired"), "A 401 on a toggle signs the master out")

        // Custom services.
        let (services, _) = try await signedInState()
        let customStore = services.bookingSettingsStore
        historyMark = ScriptedProtocol.requests().count
        check(await customStore.addCustomService(named: "   ") == nil && ScriptedProtocol.requests().count == historyMark, "A blank name sends nothing")
        let waxID = UUID(), gelID = UUID()
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": waxID.uuidString, "name": "Wax"]))])
        check(await customStore.addCustomService(named: "  Wax ")?.id == waxID, "A custom service is added")
        let customPosts = ScriptedProtocol.requests().dropFirst(historyMark).filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("/custom-services") }
        check(customPosts.count == 1, "A custom service is sent once")
        let waxBody = try body(customPosts[0])
        check(waxBody["name"] as? String == "Wax" && waxBody["requestId"] != nil, "The name is trimmed and sent with a request id")
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": waxID.uuidString, "name": "Wax"]))])
        _ = await customStore.addCustomService(named: "Wax again")
        check(customStore.customServices.map(\.id) == [waxID], "An id the list already has is not added twice")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await customStore.deleteCustomService(BackendCustomService(id: waxID, name: "Wax")) && customStore.customServices.isEmpty, "A custom service is deleted")
        check(ScriptedProtocol.requests().dropFirst(historyMark).contains { $0.httpMethod == "DELETE" && $0.url!.path.hasSuffix("/custom-services/" + waxID.uuidString.lowercased()) },
              "The delete path carries the lowercase id")
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": gelID.uuidString, "name": "Gel"]))])
        let gel = await customStore.addCustomService(named: "Gel")
        ScriptedProtocol.enqueue([.response(404, boom)])
        check(await customStore.deleteCustomService(gel!) && customStore.customServices.isEmpty && services.session.lastError == nil, "A service already removed elsewhere counts as deleted")
        // An unchanged retry after a transport failure reuses the request id, so a lost answer cannot add the service twice.
        historyMark = ScriptedProtocol.requests().count
        let foamID = UUID()
        ScriptedProtocol.enqueue([.failure])
        let lostFoam = await customStore.addCustomService(named: "Foam")
        check(lostFoam == nil && services.session.lastError != nil && customStore.customServices.isEmpty, "A lost answer adds nothing and shows an error")
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": foamID.uuidString, "name": "Foam"]))])
        let foam = await customStore.addCustomService(named: "Foam")
        check(foam?.id == foamID && customStore.customServices == [foam!], "The retry adds the service")
        let foamPosts = ScriptedProtocol.requests().dropFirst(historyMark).filter { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("/custom-services") }
        check(foamPosts.count == 2, "The service was sent twice")
        let firstFoamID = try body(foamPosts[0])["requestId"] as? String
        let secondFoamID = try body(foamPosts[1])["requestId"] as? String
        check(firstFoamID != nil && firstFoamID == secondFoamID, "The unchanged retry reuses its request id")
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await customStore.deleteCustomService(foam!) && customStore.customServices.isEmpty, "The retried service is removed again")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, try home())])
        check(await services.session.refreshWorkspace(), "A workspace refresh succeeds")
        check(!ScriptedProtocol.requests().dropFirst(historyMark).contains { $0.url!.path.hasSuffix("/custom-services") }, "A workspace refresh does not read custom services")

        // Sign-out empties the page and the custom services.
        ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-out", month: 1))])
        await customStore.loadPage()
        ScriptedProtocol.enqueue([.response(201, try JSONSerialization.data(withJSONObject: ["id": gelID.uuidString, "name": "Gel"]))])
        _ = await customStore.addCustomService(named: "Gel")
        check(customStore.bookingPage != nil && customStore.customServices.count == 1, "A page and a service are loaded before sign-out")
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await services.session.signOut(), "Sign-out succeeds")
        check(customStore.bookingPage == nil && customStore.customServices.isEmpty, "Sign-out empties the booking page and the custom services")

        // Booking requests: Home's waiting list, its confirm save, and the Notifications feed.
        func requestEvent(_ id: UUID, hours: Double, status: String = "pending", kind: String = "booking") -> [String: Any] {
            let start = Date().addingTimeInterval(hours * 3600)
            return ["id": id.uuidString, "kind": kind, "clientName": "Client", "clientPhone": "+77000000003",
                    "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(3600)),
                    "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 60, "priceMinor": 500_000]] as [[String: Any]],
                    "note": "", "remindClient": false, "status": status]
        }
        func requestsPage(_ events: [[String: Any]]) throws -> Data { try JSONSerialization.data(withJSONObject: ["items": events]) }
        func requestReads(since count: Int) -> Int {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/booking-requests") && $0.httpMethod == "GET" }.count
        }
        func confirmPuts(since count: Int, _ id: UUID) -> [URLRequest] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/bookings/\(id.uuidString)/confirm") && $0.httpMethod == "PUT" }
        }

        let (waiting, _) = try await signedInState()
        let waitingStore = waiting.bookingRequestsStore
        check(!waitingStore.hasPendingRequest && waitingStore.incomingRequests.isEmpty, "A real session starts with no waiting requests")
        let r1 = UUID(), r2 = UUID(), r3 = UUID()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(r1, hours: 48), requestEvent(r2, hours: 24),
                                                                                            requestEvent(r3, hours: 30, status: "scheduled")]))])
        let firstLoad = Task { await waitingStore.load() }
        let secondLoad = Task { await waitingStore.load() }
        await firstLoad.value
        await secondLoad.value
        check(requestReads(since: historyMark) == 1, "Two loads at once send one booking-requests read")
        check(waitingStore.incomingRequests.map(\.id) == [r2, r1] && waitingStore.hasPendingRequest, "Waiting requests are listed earliest first")
        check(waiting.bookingsStore.pendingBookings.map(\.id) == [r2, r1] && waiting.bookingsStore.bookings.contains { $0.id == r3 && !$0.isPending }, "Every item reaches the shared bookings; only pending ones are waiting")

        // A pending booking that the next response no longer has leaves the shared list.
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(r2, hours: 24)]))])
        await waitingStore.load()
        check(waitingStore.incomingRequests.map(\.id) == [r2] && !waiting.bookingsStore.bookings.contains { $0.id == r1 } && waiting.bookingsStore.bookings.contains { $0.id == r3 }, "A gone request leaves; a confirmed booking stays")

        // A failed read shows the shared error and keeps the list.
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(500, boom)])
        await waitingStore.load()
        check(waiting.session.lastError == "Boom" && waitingStore.incomingRequests.map(\.id) == [r2], "A failed requests read sets the error and keeps the list")

        // A response that was in flight during a decision is dropped.
        ScriptedProtocol.enqueue(path: "booking-requests", [.held(200, try requestsPage([requestEvent(r1, hours: 48), requestEvent(r2, hours: 24)]))])
        let slowLoad = Task { await waitingStore.load() }
        try await awaitHeld()
        waitingStore.removeAfterDecision(r2, hasPending: false)
        ScriptedProtocol.releaseHeld()
        await slowLoad.value
        check(waitingStore.incomingRequests.isEmpty && !waitingStore.hasPendingRequest, "A load that a decision overtook does not bring the request back")

        // Confirm from Home: the busy save, then the list and the shared booking follow.
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(r2, hours: 24)]))])
        await waitingStore.load()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await waitingStore.confirm(r2), "Confirm succeeds")
        let puts = confirmPuts(since: historyMark, r2)
        check(puts.count == 1, "Confirm sends one PUT")
        check(try body(puts[0]).isEmpty, "Confirm sends an empty body")
        check(waitingStore.incomingRequests.isEmpty && !waitingStore.hasPendingRequest && waiting.bookingsStore.bookings.first { $0.id == r2 }?.isPending == false, "A confirmed request leaves the list and is no longer pending")
        check(homeReads(since: historyMark) == 1, "Confirm re-reads Home")

        // A busy lock refuses a second save without a request.
        let holding = Task { await waiting.session.write { try await Task.sleep(nanoseconds: 300_000_000) } }
        for _ in 0..<100 where !waiting.session.isBusy { try await Task.sleep(nanoseconds: 5_000_000) }
        historyMark = ScriptedProtocol.requests().count
        check(!(await waitingStore.confirm(r1)) && confirmPuts(since: historyMark, r1).isEmpty, "Confirm while another save runs sends nothing")
        _ = await holding.value

        // A failed confirm keeps the request; a 401 signs out.
        let (failingConfirm, _) = try await signedInState()
        let failingStore = failingConfirm.bookingRequestsStore
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(r1, hours: 48)]))])
        await failingStore.load()
        ScriptedProtocol.enqueue([.response(500, boom)])
        check(!(await failingStore.confirm(r1)), "A failed confirm returns false")
        let keptIDs: [UUID] = failingStore.incomingRequests.map { $0.id }
        check(failingConfirm.session.lastError == "Boom" && keptIDs == [r1], "A failed confirm keeps the request and shows the error")
        failingConfirm.session.logOut()
        check(failingStore.incomingRequests.isEmpty && !failingStore.hasPendingRequest, "Sign-out empties the waiting requests")
        let (expiring, expiringMemory) = try await signedInState()
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(r1, hours: 48)]))])
        await expiring.bookingRequestsStore.load()
        ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await expiring.bookingRequestsStore.confirm(r1)), "A confirm fails on 401")
        check(expiringMemory.value == nil && expiring.router.screen == .auth && expiring.bookingRequestsStore.incomingRequests.isEmpty, "A 401 on confirm signs the master out")

        // The Notifications feed goes straight to the backend, with no shared request rules.
        func notification(_ id: UUID, eventID: UUID = UUID(), kind: String = "booking_request", status: String = "pending") -> [String: Any] {
            ["id": id.uuidString, "kind": kind, "createdAt": BackendDate.string(Date()), "event": requestEvent(eventID, hours: 24, status: status)]
        }
        func feedPage(_ items: [[String: Any]], cursor: String? = nil, unread: Int = 0, pending: Int = 0) throws -> Data {
            var page: [String: Any] = ["items": items, "unreadCount": unread, "pendingCount": pending]
            if let cursor { page["nextCursor"] = cursor }
            return try JSONSerialization.data(withJSONObject: page)
        }
        func feedQueries(since count: Int) -> [String] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/notifications") }.map { $0.url!.query ?? "" }
        }
        let (feedState, feedMemory) = try await signedInState()
        let refreshed = RefreshCounter()
        let feed = NotificationsViewModel(store: feedState.bookingRequestsStore, settings: feedState.bookingSettingsStore, refreshWorkspace: { refreshed.count += 1 })
        let n1 = UUID(), n2 = UUID(), n3 = UUID(), e1 = UUID()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "notifications", [.response(200, try feedPage([notification(n1, eventID: e1), notification(n2, kind: "booking_cancelled", status: "cancelled")], cursor: "A B", unread: 2, pending: 1))])
        await feed.reload()
        check(feedQueries(since: historyMark) == ["filter=all&limit=20&confirmations=1"], "The feed asks for the first page of all notifications")
        check(feed.items.map(\.id) == [n1, n2] && feed.nextCursor == "A B" && feed.unreadCount == 2 && feed.pendingCount == 1 && feed.loadedFilter == "all" && feed.loadError == nil && !feed.loading, "A feed load sets the rows, cursor, counts and loaded filter")
        check(feedState.session.lastError == nil, "A feed read shows no shared error")

        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "notifications", [.response(200, try feedPage([notification(n2, kind: "booking_cancelled", status: "cancelled"), notification(n3)], unread: 3, pending: 2))])
        await feed.loadMore()
        check(feedQueries(since: historyMark) == ["filter=all&limit=20&confirmations=1&cursor=A%20B"], "The next page sends the cursor percent-encoded")
        check(feed.items.map(\.id) == [n1, n2, n3] && feed.nextCursor == nil && feed.unreadCount == 3 && feed.pendingCount == 2, "The next page skips rows already listed and updates the counts")

        feed.select(.requests)
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "notifications", [.response(200, try feedPage([notification(n1, eventID: e1)], pending: 1))])
        await feed.reload()
        check(feedQueries(since: historyMark) == ["filter=requests&limit=20&confirmations=1"] && feed.loadedFilter == "requests" && feed.items.map(\.id) == [n1], "A filter change reloads the first page of that filter")

        // A reload that a newer one overtook is dropped.
        ScriptedProtocol.enqueue(path: "notifications", [.held(200, try feedPage([notification(n2)])), .response(200, try feedPage([notification(n3)]))])
        let slowFeed = Task { await feed.reload() }
        try await awaitHeld()
        await feed.reload()
        ScriptedProtocol.releaseHeld()
        await slowFeed.value
        check(feed.items.map(\.id) == [n3], "A stale feed response is dropped")

        // Deciding changes the card at once, sends the PUT and refreshes the workspace.
        ScriptedProtocol.enqueue(path: "notifications", [.response(200, try feedPage([notification(n1, eventID: e1)], pending: 1))])
        await feed.reload()
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        await feed.decide(feed.items[0], confirm: true)
        let decisions = confirmPuts(since: historyMark, e1)
        check(decisions.count == 1, "A feed confirm sends one PUT")
        check(try body(decisions[0]).isEmpty, "A feed confirm sends an empty body")
        check(feed.items[0].event.status == "scheduled" && feed.pendingCount == 0 && refreshed.count == 1 && !feed.acting && feedState.session.lastError == nil, "A feed confirm updates the card, refreshes once and sets no shared error")

        // A failed decision shows the error on the screen and reloads the feed.
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(500, boom)])
        ScriptedProtocol.enqueue(path: "notifications", [.response(200, try feedPage([notification(n1, eventID: e1)], pending: 1))])
        await feed.decide(feed.items[0], confirm: false)
        check(feedQueries(since: historyMark).count == 1 && feed.items[0].event.status == "pending" && feed.pendingCount == 1 && refreshed.count == 1 && feedState.session.lastError == nil, "A failed feed decision reloads the feed and does not refresh")

        // A 401 on the feed does not sign out.
        ScriptedProtocol.enqueue(path: "notifications", [.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        await feed.reload()
        check(feed.loadError != nil && feedMemory.value != nil && feedState.router.screen == .registration && feedState.session.lastError == nil, "A 401 on the feed only shows on the screen")

        // Bookings: the saves on one booking, the client's visits, the day replacement rules and the derived values.
        func bookingPuts(since count: Int, _ id: UUID, _ action: String) -> [URLRequest] {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/bookings/\(id.uuidString)/\(action)") && $0.httpMethod == "PUT" }
        }
        func visitReads(since count: Int, _ client: UUID) -> Int {
            ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/clients/\(client.uuidString)/visits") && $0.httpMethod == "GET" }.count
        }
        /// Puts events into the shared list through the requests read.
        func loadRequests(_ target: AppDependencies, _ events: [[String: Any]]) async throws {
            ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage(events))])
            await target.bookingRequestsStore.load()
        }
        func visitEvent(_ id: UUID, hoursAgo: Double, phone: String = "+77000000003", status: String = "completed", note: String = "") -> [String: Any] {
            let start = Date().addingTimeInterval(-hoursAgo * 3600)
            return ["id": id.uuidString, "kind": "booking", "clientName": "Client", "clientPhone": phone,
                    "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(3600)),
                    "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 60, "priceMinor": 500_000]] as [[String: Any]],
                    "note": note, "remindClient": false, "status": status]
        }

        // Cancel: one PUT with an empty body, the id joins the cancelled set, the request leaves, Home is re-read.
        let (cancelling, cancellingMemory) = try await signedInState()
        let cancelStore = cancelling.bookingsStore
        let k1 = UUID(), k2 = UUID()
        try await loadRequests(cancelling, [requestEvent(k1, hours: 24), requestEvent(k2, hours: 30)])
        check(cancelling.bookingRequestsStore.incomingRequests.map(\.id) == [k1, k2], "Two requests wait before the cancel")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue(path: "booking-requests", [.response(200, try requestsPage([requestEvent(k2, hours: 30)]))])
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.cancelSavedAppointment(id: k1), "A cancel succeeds")
        let cancelPuts = bookingPuts(since: historyMark, k1, "cancel")
        check(cancelPuts.count == 1, "A cancel sends one PUT")
        check(try body(cancelPuts[0]).isEmpty, "A cancel sends an empty body")
        check(cancelStore.cancelledAppointmentIDs == [k1] && cancelling.session.lastError == nil, "The booking joins the cancelled set")
        check(cancelling.bookingRequestsStore.incomingRequests.map(\.id) == [k2] && cancelling.bookingRequestsStore.hasPendingRequest, "A cancelled request leaves the waiting list")
        check(homeReads(since: historyMark) == 1, "A cancel re-reads Home")

        // A failed cancel keeps everything and shows the error.
        ScriptedProtocol.enqueue([.response(500, boom)])
        check(!(await cancelStore.cancelSavedAppointment(id: k2)), "A failed cancel returns false")
        check(cancelStore.cancelledAppointmentIDs == [k1] && cancelling.session.lastError == "Boom" && cancelling.bookingRequestsStore.incomingRequests.map(\.id) == [k2],
              "A failed cancel changes nothing and shows the error")

        // Restore: one PUT with an empty body, the id leaves the cancelled set, Home is re-read.
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.restoreAppointment(id: k1), "A restore succeeds")
        let restorePuts = bookingPuts(since: historyMark, k1, "restore")
        check(restorePuts.count == 1, "A restore sends one PUT")
        check(try body(restorePuts[0]).isEmpty, "A restore sends an empty body")
        check(cancelStore.cancelledAppointmentIDs.isEmpty && homeReads(since: historyMark) == 1, "A restore clears the cancelled flag and re-reads Home")

        // No-show: the set changes only after the server confirms.
        let nsID = UUID()
        try await loadRequests(cancelling, [requestEvent(nsID, hours: 24, status: "scheduled")])
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.setNoShow(id: nsID, true), "Marking a no-show succeeds")
        let noShowPuts = bookingPuts(since: historyMark, nsID, "attendance")
        check(noShowPuts.count == 1, "A no-show sends one PUT")
        check(try body(noShowPuts[0])["noShow"] as? Bool == true, "A no-show sends noShow true")
        check(cancelStore.noShowAppointmentIDs == [nsID], "A confirmed no-show joins the set")
        check(homeReads(since: historyMark) == 1, "A no-show re-reads Home")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.setNoShow(id: nsID, false), "Restoring a no-show succeeds")
        let backPuts = bookingPuts(since: historyMark, nsID, "attendance")
        check(backPuts.count == 1, "Restoring a no-show sends one PUT")
        check(try body(backPuts[0])["noShow"] as? Bool == false, "Restoring sends noShow false")
        check(cancelStore.noShowAppointmentIDs.isEmpty, "A restored no-show leaves the set")
        ScriptedProtocol.enqueue([.response(500, boom)])
        check(!(await cancelStore.setNoShow(id: nsID, true)) && cancelStore.noShowAppointmentIDs.isEmpty, "A failed no-show leaves the set alone")

        // Note: trimmed, no re-read; a failure keeps the old note.
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await cancelStore.saveBookingNote(id: nsID, note: "  Bring ID \n"), "A note saves")
        let notePuts = bookingPuts(since: historyMark, nsID, "note")
        check(notePuts.count == 1, "A note sends one PUT")
        check(try body(notePuts[0])["note"] as? String == "Bring ID", "The note is sent trimmed")
        check(cancelStore.booking(id: nsID)?.note == "Bring ID" && homeReads(since: historyMark) == 0, "The local note follows and Home is not re-read")
        ScriptedProtocol.enqueue([.response(500, boom)])
        check(!(await cancelStore.saveBookingNote(id: nsID, note: "Other")) && cancelStore.booking(id: nsID)?.note == "Bring ID", "A failed note save keeps the old note")

        // Amount: minor units, Home re-read for the totals; nil is sent as null; a failure keeps the old amount.
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.saveBookingAmount(id: nsID, amount: 12_500), "An amount saves")
        let amountPuts = bookingPuts(since: historyMark, nsID, "amount")
        check(amountPuts.count == 1, "An amount sends one PUT")
        check(try body(amountPuts[0])["amountMinor"] as? Int == 1_250_000, "The amount is sent in minor units")
        check(homeReads(since: historyMark) == 1, "An amount re-reads Home")
        historyMark = ScriptedProtocol.requests().count
        ScriptedProtocol.enqueue([.response(200, historyOK), .response(200, try home())])
        check(await cancelStore.saveBookingAmount(id: nsID, amount: nil), "Resetting the amount saves")
        let resetPuts = bookingPuts(since: historyMark, nsID, "amount")
        check(resetPuts.count == 1, "A reset sends one PUT")
        check(try body(resetPuts[0])["amountMinor"] is NSNull, "A reset sends amountMinor null")
        ScriptedProtocol.enqueue([.response(409, Data(#"{"message":"Not done"}"#.utf8))])
        check(!(await cancelStore.saveBookingAmount(id: nsID, amount: 9_000)), "A refused amount fails")

        // A 401 on cancel signs out.
        let (expiredCancel, expiredCancelMemory) = try await signedInState()
        ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await expiredCancel.bookingsStore.cancelSavedAppointment(id: UUID())), "A cancel fails on 401")
        check(expiredCancelMemory.value == nil && expiredCancel.router.screen == .auth && cancellingMemory.value != nil, "A 401 on cancel signs the master out")

        // Client visits: the phone's bookings are replaced by the page, in its order.
        let cv = UUID()
        let visitPath = "clients/\(cv.uuidString)/visits"
        let v0 = UUID(), v1 = UUID(), v2 = UUID(), vA = UUID(), vB = UUID()
        let (visiting, _) = try await signedInState()
        try await loadRequests(visiting, [requestEvent(v0, hours: 24, status: "scheduled")])
        ScriptedProtocol.enqueue(path: visitPath, [.response(200, try requestsPage([requestEvent(v1, hours: 5, status: "scheduled"), requestEvent(v2, hours: 6, status: "scheduled")]))])
        await visiting.bookingsStore.loadClientVisits(cv)
        check(visiting.bookingsStore.bookings.map(\.id) == [v1, v2] && visiting.session.lastError == nil, "Visits replace the client's bookings, in the page's order")
        ScriptedProtocol.enqueue(path: visitPath, [.response(500, boom)])
        await visiting.bookingsStore.loadClientVisits(cv)
        check(visiting.session.lastError == "Boom" && visiting.bookingsStore.bookings.map(\.id) == [v1, v2], "A failed visits read shows the error and keeps the list")

        // A read overtaken by a save is retried: two GETs, and the fresh answer is applied.
        let (retrying, _) = try await signedInState()
        ScriptedProtocol.enqueue(path: visitPath, [.held(200, try requestsPage([requestEvent(vA, hours: 5, status: "scheduled")])),
                                                   .response(200, try requestsPage([requestEvent(vB, hours: 6, status: "scheduled")]))])
        historyMark = ScriptedProtocol.requests().count
        let retryLoad = Task { await retrying.bookingsStore.loadClientVisits(cv) }
        try await awaitHeld()
        ScriptedProtocol.enqueue([.response(200, historyOK)])
        check(await retrying.bookingsStore.saveBookingNote(id: UUID(), note: "Between"), "A save runs while the visits read is held")
        ScriptedProtocol.releaseHeld()
        await retryLoad.value
        check(visitReads(since: historyMark, cv) == 2, "A visits read overtaken by a save is sent again")
        check(retrying.bookingsStore.bookings.map(\.id) == [vB] && retrying.session.lastError == nil, "The fresh answer is applied and the old one is not")

        // A read superseded by a newer read of the same path is dropped silently.
        let (newer, _) = try await signedInState()
        ScriptedProtocol.enqueue(path: visitPath, [.held(200, try requestsPage([requestEvent(vA, hours: 5, status: "scheduled")])),
                                                   .response(200, try requestsPage([requestEvent(vB, hours: 6, status: "scheduled")]))])
        historyMark = ScriptedProtocol.requests().count
        let slowVisits = Task { await newer.bookingsStore.loadClientVisits(cv) }
        try await awaitHeld()
        await newer.bookingsStore.loadClientVisits(cv)
        ScriptedProtocol.releaseHeld()
        await slowVisits.value
        check(visitReads(since: historyMark, cv) == 2 && newer.bookingsStore.bookings.map(\.id) == [vB] && newer.session.lastError == nil,
              "A visits read that a newer one overtook changes nothing and shows no error")

        // A read from before a sign-out is dropped silently.
        let (leaving, _) = try await signedInState()
        ScriptedProtocol.enqueue(path: visitPath, [.held(200, try requestsPage([requestEvent(vA, hours: 5, status: "scheduled")]))])
        historyMark = ScriptedProtocol.requests().count
        let lateVisits = Task { await leaving.bookingsStore.loadClientVisits(cv) }
        try await awaitHeld()
        leaving.session.logOut()
        ScriptedProtocol.releaseHeld()
        await lateVisits.value
        check(visitReads(since: historyMark, cv) == 1 && leaving.bookingsStore.bookings.isEmpty && leaving.session.lastError == nil,
              "A visits read that answers after sign-out changes nothing and sends no further request")

        // Day replacement. Home keeps waiting, cancelled and missed rows of its day; a day page keeps only the last two.
        // The requests answer is held so the state can be read between the Home and the requests applying.
        let dayD = BookingCalendar.calendar.startOfDay(for: Date())
        let dayNext = BookingCalendar.calendar.date(byAdding: .day, value: 1, to: dayD)!
        let nextKey = BackendDate.day(dayNext)
        func dayEvent(_ id: UUID, on day: Date, minute: Int, status: String = "scheduled", kind: String = "booking") -> [String: Any] {
            let start = BookingCalendar.date(on: day, minute: minute)!
            return ["id": id.uuidString, "kind": kind, "clientName": "Client", "clientPhone": "+77000000003",
                    "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(1800)),
                    "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 30, "priceMinor": 500_000]] as [[String: Any]],
                    "note": "", "remindClient": false, "status": status]
        }
        func homeWith(_ events: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["master": ["id": masterID.uuidString, "phone": "+77000000001", "profileComplete": false, "profile": [:]] as [String: Any],
                "events": events, "closed": false, "day": BackendDate.day(dayD)])
        }
        func dayPage(_ day: Date, _ events: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["day": BackendDate.day(day), "events": events, "closed": false])
        }
        let s1 = UUID(), s2 = UUID(), pp = UUID(), cc = UUID(), nn = UUID(), br1 = UUID(), br2 = UUID(), oo = UUID()
        let dayMemory = MemorySession()
        dayMemory.value = StoredSession(token: String(repeating: "d", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: masterID)
        let dayState = AppDependencies(backend: BackendClient(baseURL: url, session: session, store: dayMemory))
        let dayStore = dayState.bookingsStore
        let pendingRow = dayEvent(pp, on: dayD, minute: 660, status: "pending")
        ScriptedProtocol.enqueue(path: "booking-requests", [.held(200, try requestsPage([pendingRow]))])
        ScriptedProtocol.enqueue([.response(200, try homeWith([dayEvent(s1, on: dayD, minute: 600), pendingRow, dayEvent(cc, on: dayD, minute: 720, status: "cancelled"),
                                                                dayEvent(nn, on: dayD, minute: 780, status: "no_show"), dayEvent(br1, on: dayD, minute: 840, kind: "break")]))])
        await dayState.session.restoreSession()
        try await awaitHeld()
        check(Set(dayStore.bookings.map(\.id)) == [s1, pp, cc, nn], "Home puts its bookings in the list and its break outside it")
        check(dayStore.cancelledAppointmentIDs == [cc] && dayStore.noShowAppointmentIDs == [nn] && dayState.breaksStore.breaks.map(\.id) == [br1], "Home sets the statuses and the day's breaks")
        ScriptedProtocol.releaseHeld()
        try await Task.sleep(nanoseconds: 100_000_000)

        // Another day's row.
        ScriptedProtocol.enqueue(path: "days/\(nextKey)", [.response(200, try dayPage(dayNext, [dayEvent(oo, on: dayNext, minute: 600)]))])
        await dayState.scheduleStore.loadDay(dayNext)
        check(dayStore.bookings.contains { $0.id == oo }, "A day page adds its row")

        // A second Home: the waiting, cancelled and missed rows stay, the ordinary row is replaced, the breaks follow the response.
        ScriptedProtocol.enqueue(path: "booking-requests", [.held(200, try requestsPage([pendingRow]))])
        ScriptedProtocol.enqueue(path: "days/\(nextKey)", [.response(200, try dayPage(dayNext, [dayEvent(oo, on: dayNext, minute: 600)]))])
        ScriptedProtocol.enqueue([.response(200, try homeWith([dayEvent(s2, on: dayD, minute: 900), dayEvent(br2, on: dayD, minute: 960, kind: "break")]))])
        let secondHome = Task { await dayState.session.refreshWorkspace() }
        try await awaitHeld()
        check(Set(dayStore.bookings.map(\.id)) == [pp, cc, nn, s2, oo], "Home keeps a waiting, cancelled and missed row it no longer lists, drops the ordinary one, and leaves other days")
        check(dayState.breaksStore.breaks.map(\.id) == [br2] && !dayStore.bookings.contains { $0.id == br2 }, "The day's breaks are replaced and never enter the bookings")
        check(dayStore.cancelledAppointmentIDs == [cc] && dayStore.noShowAppointmentIDs == [nn], "The statuses stay as they were")
        ScriptedProtocol.releaseHeld()
        _ = await secondHome.value

        // A day page: the waiting row is replaced too; cancelled and missed rows stay.
        ScriptedProtocol.enqueue(path: "days/\(BackendDate.day(dayD))", [.response(200, try dayPage(dayD, [dayEvent(s2, on: dayD, minute: 900)]))])
        await dayState.scheduleStore.loadDay(dayD)
        check(Set(dayStore.bookings.map(\.id)) == [cc, nn, s2, oo], "A day page drops a waiting row it no longer lists, keeps cancelled and missed rows, and leaves other days")
        check(dayState.breaksStore.breaks.isEmpty, "A day page replaces the day's breaks")
        // A listed row takes its status from the response.
        ScriptedProtocol.enqueue(path: "days/\(BackendDate.day(dayD))", [.response(200, try dayPage(dayD, [dayEvent(s2, on: dayD, minute: 900), dayEvent(cc, on: dayD, minute: 720)]))])
        await dayState.scheduleStore.loadDay(dayD)
        check(dayStore.cancelledAppointmentIDs.isEmpty && dayStore.noShowAppointmentIDs == [nn] && dayState.session.lastError == nil, "A listed row's status replaces the old flag")

        // Schedule saves and reads: the bodies, the paths, the refresh that follows, stale answers and the marks cache.
        do {
            let cal = BookingCalendar.calendar
            let t0 = cal.startOfDay(for: Date())
            func day(_ offset: Int) -> Date { cal.date(byAdding: .day, value: offset, to: t0)! }
            func json(_ object: [String: Any]) -> Data { try! JSONSerialization.data(withJSONObject: object) }
            func sent(since count: Int) -> [URLRequest] { Array(ScriptedProtocol.requests().dropFirst(count)) }
            func route(_ request: URLRequest) -> String { request.url!.path.replacingOccurrences(of: "/v1/", with: "") }
            func jsonBody(_ request: URLRequest) -> [String: Any] {
                ((try? JSONSerialization.jsonObject(with: request.httpBody ?? Data())) as? [String: Any]) ?? [:]
            }
            let bookDay = day(2)
            let bookKey = BackendDate.day(bookDay)
            let bookStart = BookingCalendar.date(on: bookDay, minute: 600)!
            let cut = BookingService(name: "Cut", minutes: 30, price: 1000)
            let visitor = ClientMocks.all[0]

            // A booking: one POST with the whole request, then the state, the banner and the refresh.
            let (booker, _) = try await signedInState()
            let bookedID = UUID()
            ScriptedProtocol.enqueue([.response(201, json(["ids": [bookedID.uuidString]])), .response(200, try home())])
            // The booked day's read is held, so the state right after the save can be looked at before the day replaces it.
            ScriptedProtocol.enqueue(path: "days/\(bookKey)", [.held(200, try dayPage(bookDay, [dayEvent(bookedID, on: bookDay, minute: 600)]))])
            var mark = ScriptedProtocol.requests().count
            let saving = Task { await booker.newAppointmentStore.saveBookings(client: visitor, services: [cut], starts: [bookStart], note: "  Note \n", remindClient: true, bufferMinutes: 15) }
            try await awaitHeld()
            check(booker.bookingsStore.bookings.contains { $0.id == bookedID && $0.bufferMinutes == 0 && $0.clientName == visitor.name && $0.note == "Note" },
                  "The booking joins the list with the server's id and trimmed note, and no break")
            check(booker.clientsStore.clients.contains { $0.name == visitor.name }, "The client joins the roster")
            check(booker.newAppointmentStore.createdAppointmentToReveal == bookedID && booker.scheduleStore.scheduleDate == bookStart
                  && booker.newAppointmentStore.appointmentNotice == L("banner.appointmentAdded"), "The new booking is revealed with its banner")
            ScriptedProtocol.releaseHeld()
            let booked = await saving.value
            var after = sent(since: mark)
            check(booked, "A booking is saved")
            let posts = after.filter { $0.httpMethod == "POST" && route($0) == "bookings" }
            check(posts.count == 1, "One request creates the booking")
            let bookingBody = jsonBody(posts[0])
            check(bookingBody["note"] as? String == "Note" && bookingBody["remindClient"] as? Bool == true && bookingBody["bufferMinutes"] as? Int == 15
                  && bookingBody["starts"] as? [String] == [BackendDate.string(bookStart)] && bookingBody["requestId"] is String && bookingBody["discount"] == nil,
                  "The request carries the note, reminder, break, start and an idempotency key, and no discount")
            check((bookingBody["client"] as? [String: Any])?["name"] as? String == visitor.name
                  && ((bookingBody["services"] as? [[String: Any]])?.first?["priceMinor"] as? Int) == 100_000, "The request carries the client and the services in minor units")
            let order = after.map(route)
            func index(_ name: String) -> Int? { order.firstIndex(of: name) }
            check(index("bookings") != nil && index("home") != nil && index("marked-days") != nil && index("booking-page") != nil && index("days/\(bookKey)") != nil
                  && index("bookings")! < index("home")! && index("home")! < index("marked-days")! && index("marked-days")! < index("booking-page")! && index("booking-page")! < index("days/\(bookKey)")!,
                  "The save is followed by Home, the marks, the booking page and the booked day, in that order")

            // A response with the wrong number of ids is an error and refreshes nothing.
            let (mismatch, _) = try await signedInState()
            ScriptedProtocol.enqueue([.response(201, json(["ids": [String]()]))])
            mark = ScriptedProtocol.requests().count
            let mismatched = await mismatch.newAppointmentStore.saveBookings(client: visitor, services: [cut], starts: [bookStart], note: "", remindClient: false)
            after = sent(since: mark)
            check(!mismatched && mismatch.session.lastError == BackendError.invalidResponse.localizedDescription, "A response without the ids is an error")
            check(mismatch.bookingsStore.bookings.isEmpty && mismatch.newAppointmentStore.appointmentNotice == nil && !after.map(route).contains("home"), "Nothing is added or refreshed")

            // A break: one POST, added once, its day read again.
            let (breaker, _) = try await signedInState()
            let breakID = UUID()
            // The server's day lists the break, as it would after the save.
            let breakDayPage = try dayPage(bookDay, [dayEvent(breakID, on: bookDay, minute: 600, kind: "break")])
            ScriptedProtocol.enqueue([.response(201, json(["id": breakID.uuidString])), .response(200, try home())])
            ScriptedProtocol.enqueue(path: "days/\(bookKey)", [.response(200, breakDayPage), .response(200, breakDayPage)])
            mark = ScriptedProtocol.requests().count
            let breakSaved = await breaker.scheduleStore.saveBreak(start: bookStart, minutes: 30)
            after = sent(since: mark)
            let breakPost = after.first { $0.httpMethod == "POST" && route($0) == "breaks" }
            check(breakSaved && breakPost != nil && jsonBody(breakPost!)["start"] as? String == BackendDate.string(bookStart) && jsonBody(breakPost!)["minutes"] as? Int == 30
                  && jsonBody(breakPost!)["requestId"] is String, "A break is one POST with its start, length and an idempotency key")
            check(breaker.breaksStore.breaks.map(\.id) == [breakID] && after.map(route).contains("days/\(bookKey)"), "The break joins the breaks and its day is read again")
            ScriptedProtocol.enqueue([.response(201, json(["id": breakID.uuidString])), .response(200, try home())])
            let breakAgain = await breaker.scheduleStore.saveBreak(start: bookStart, minutes: 30)
            check(breakAgain && breaker.breaksStore.breaks.map(\.id) == [breakID], "A break the list already has is not added twice")

            // Closing a day: one PUT, then the local set.
            ScriptedProtocol.enqueue([.response(200, json(["ok": true])), .response(200, try home())])
            mark = ScriptedProtocol.requests().count
            let closedSaved = await breaker.scheduleStore.saveDayClosed(bookDay, closed: true)
            after = sent(since: mark)
            let put = after.first { $0.httpMethod == "PUT" }
            check(closedSaved && put != nil && route(put!) == "closed-days/\(bookKey)" && jsonBody(put!)["closed"] as? Bool == true, "Closing a day is one PUT with the flag")
            check(breaker.scheduleStore.isDayClosed(bookDay), "The day is closed locally")

            // Free times: the path, the cache key, no request outside 5...720 minutes, and a save empties the cache.
            let (avail, _) = try await signedInState()
            ScriptedProtocol.enqueue(path: "availability", [.response(200, json(["starts": [BackendDate.string(bookStart)]]))])
            mark = ScriptedProtocol.requests().count
            await avail.scheduleStore.loadAvailability(on: bookDay, minutes: 30, buffer: 15)
            after = sent(since: mark)
            check(after.count == 1 && after[0].url?.query == "day=\(bookKey)&minutes=30&buffer=15", "Free times are read with the day, length and break")
            check(avail.scheduleStore.cachedStarts(on: bookDay, minutes: 30, buffer: 15) == [bookStart], "The answer is cached for that day, length and break")
            check(avail.scheduleStore.cachedStarts(on: bookDay, minutes: 30, buffer: 0).isEmpty, "Another break length has its own entry")
            await avail.scheduleStore.loadAvailability(on: bookDay, minutes: 4)
            await avail.scheduleStore.loadAvailability(on: bookDay, minutes: 721)
            check(sent(since: mark).count == 1, "A length outside 5...720 minutes asks nothing")
            ScriptedProtocol.enqueue([.response(200, json(["ok": true])), .response(200, try home())])
            _ = await avail.scheduleStore.saveDayClosed(bookDay, closed: false)
            check(avail.scheduleStore.cachedStarts(on: bookDay, minutes: 30, buffer: 15).isEmpty, "A save empties the cached free times")

            // A day read that fails: the current one marks the day, a stale one does not.
            let failKey = BackendDate.day(day(3))
            let (failing, _) = try await signedInState()
            ScriptedProtocol.enqueue(path: "days/\(failKey)", [.response(500, json(["message": "Boom"]))])
            await failing.scheduleStore.loadDay(day(3))
            check(failing.scheduleStore.dayLoadFailed == failKey && failing.session.lastError != nil && !failing.scheduleStore.hasLoadedDay(day(3)), "A failed day read marks the day and shows the error")
            let (stale, _) = try await signedInState()
            ScriptedProtocol.enqueue(path: "days/\(failKey)", [.held(500, json(["message": "Boom"]))])
            let slow = Task { await stale.scheduleStore.loadDay(day(3)) }
            try await awaitHeld()
            await stale.scheduleStore.loadDay(day(4))
            ScriptedProtocol.releaseHeld()
            await slow.value
            check(stale.scheduleStore.dayLoadFailed == nil && stale.session.lastError == nil && stale.scheduleStore.hasLoadedDay(day(4)), "A day read made stale by a newer one does not mark the day")

            // Closed days: the answer replaces the whole set.
            let (closing, _) = try await signedInState()
            ScriptedProtocol.enqueue(path: "closed-days", [.response(200, json(["days": [bookKey, failKey]])), .response(200, json(["days": [failKey]]))])
            await closing.scheduleStore.loadClosedDays()
            check(closing.scheduleStore.isDayClosed(bookDay) && closing.scheduleStore.isDayClosed(day(3)), "The closed days are read")
            await closing.scheduleStore.loadClosedDays()
            check(!closing.scheduleStore.isDayClosed(bookDay) && closing.scheduleStore.isDayClosed(day(3)), "A later answer replaces the set")

            // Marked days: the refresh stores them for this master only.
            let marksKey = "markedDays." + masterID.uuidString
            UserDefaults.standard.removeObject(forKey: marksKey)
            let (marking, _) = try await signedInState()
            ScriptedProtocol.enqueue([.response(200, try home())])
            ScriptedProtocol.enqueue(path: "marked-days", [.response(200, json(["days": [bookKey]]))])
            let refreshed = await marking.session.refreshWorkspace()
            check(refreshed && marking.scheduleStore.markedDays == [BackendDate.parseDay(bookKey)!], "A refresh shows the marked days")
            check(UserDefaults.standard.stringArray(forKey: marksKey) == [bookKey] && UserDefaults.standard.stringArray(forKey: "markedDays." + UUID().uuidString) == nil,
                  "The marks are cached under this master's key only")
            UserDefaults.standard.removeObject(forKey: marksKey)

            // A timeline booking the server rejects keeps the draft open and shows the error.
            let (timeline, _) = try await signedInState()
            timeline.profile.draft.services = [MockService(id: cut.id, name: "Cut", duration: "30 мин", price: "1 000 ₸")]
            let draft = TimelineDraft(day: bookDay, start: 600, minutes: 60, client: visitor, serviceIDs: [cut.id])
            timeline.scheduleViewModel.timelineDraft = draft
            ScriptedProtocol.enqueue([.response(409, Data(#"{"message":"Conflict"}"#.utf8))])
            mark = ScriptedProtocol.requests().count
            let rejected = await timeline.scheduleViewModel.createFromTimeline(asBreak: false)
            check(!rejected && timeline.scheduleViewModel.timelineDraft == draft && timeline.scheduleViewModel.timelineDraft?.isSaving == false,
                  "A rejected timeline booking keeps the draft and stops saving")
            check(timeline.session.lastError != nil && timeline.bookingsStore.bookings.isEmpty && !sent(since: mark).map(route).contains("home"), "The error is shown and nothing is added or refreshed")
        }

        // Sign-in by code, sign-out and a rejected restore.
        do {
            let anonymousMemory = MemorySession()
            let anonymous = AppDependencies(backend: BackendClient(baseURL: url, session: session, store: anonymousMemory))
            var mark = ScriptedProtocol.requests().count
            check(!(await anonymous.session.verifyCode("123456")) && anonymous.session.lastError != nil && ScriptedProtocol.requests().count == mark, "A code without a challenge fails and sends nothing")

            ScriptedProtocol.enqueue([.failure])
            check(!(await anonymous.session.requestCode(phone: "+77000000001")) && anonymous.session.lastError != nil && !anonymous.router.isVerificationCodePresented, "A failed code request shows the error and stays on phone entry")

            let challengeID = UUID()
            let challenge = try JSONSerialization.data(withJSONObject: ["challengeId": challengeID.uuidString, "expiresAt": BackendDate.string(Date().addingTimeInterval(300)), "retryAfterSeconds": 30] as [String: Any])
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue([.response(200, challenge)])
            check(await anonymous.session.requestCode(phone: "+77000000001"), "A code request succeeds")
            let codeRequest = ScriptedProtocol.requests().dropFirst(mark).first { $0.url!.path.hasSuffix("/auth/request-code") }!
            check(try body(codeRequest) as NSDictionary == ["phone": "+77000000001"] as NSDictionary && codeRequest.value(forHTTPHeaderField: "Authorization") == nil, "A code request sends only the phone, unauthenticated")
            check(anonymous.session.authPhone == "+77000000001" && anonymous.router.isVerificationCodePresented && abs(anonymous.session.resendAvailableAt.timeIntervalSinceNow - 30) < 5, "The code step opens and the resend timer starts")

            var redraws = 0
            let redrawSubscription = anonymous.session.objectWillChange.sink { redraws += 1 }
            anonymous.session.report(BackendError.server(500, "Boom"))
            check(redraws > 0 && anonymous.session.lastError == "Boom", "A session change redraws the views that observe the session")
            redrawSubscription.cancel()

            let verified = try JSONSerialization.data(withJSONObject: ["token": String(repeating: "a", count: 43), "expiresAt": BackendDate.string(Date().addingTimeInterval(3600)),
                "master": ["id": masterID.uuidString, "phone": "+77000000001", "profileComplete": false, "profile": [:] as [String: Any]] as [String: Any]] as [String: Any])
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue([.response(200, verified), .failure])
            check(await anonymous.session.verifyCode("123456"), "A verified code succeeds even if the first Home download fails")
            let verifyRequest = ScriptedProtocol.requests().dropFirst(mark).first { $0.url!.path.hasSuffix("/auth/verify") }!
            check(try body(verifyRequest) as NSDictionary == ["challengeId": challengeID.uuidString.lowercased(), "code": "123456"] as NSDictionary && verifyRequest.value(forHTTPHeaderField: "Authorization") == nil,
                  "The challenge id is lowercase and the request is unauthenticated")
            check(anonymousMemory.value != nil && anonymous.router.screen == .registration && !anonymous.router.isVerificationCodePresented && anonymous.session.isRestoringSession && anonymous.session.startupError != nil,
                  "A failed first download keeps the session and offers a retry")

            let (revoked, revokedMemory) = try await signedInState()
            ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
            check(await revoked.session.signOut() && revokedMemory.value == nil && revoked.router.screen == .auth && revoked.session.authPhone.isEmpty && revoked.session.syncWarning == nil, "A session the server already revoked still signs out")

            let (refused, refusedMemory) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue([.response(500, boom)])
            check(!(await refused.session.signOut()) && refusedMemory.value != nil && refused.router.screen == .registration && refused.session.lastError == "Boom", "A failed sign-out keeps the session and shows the error")
            check(ScriptedProtocol.requests().dropFirst(mark).contains { $0.httpMethod == "DELETE" && $0.url!.path.hasSuffix("/auth/session") }, "Sign-out revokes the server session")

            let rejectedMemory = MemorySession()
            rejectedMemory.value = StoredSession(token: String(repeating: "d", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: masterID)
            let rejected = AppDependencies(backend: BackendClient(baseURL: url, session: session, store: rejectedMemory))
            ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
            await rejected.session.restoreSession()
            check(rejectedMemory.value == nil && !rejected.session.isRestoringSession && rejected.router.screen == .auth && rejected.session.lastError == nil && rejected.session.startupError == nil, "A rejected restore signs out without an error")

            // Two refreshes that overlap share one request: the second waits for the first.
            let (sharing, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue([.held(200, try home())])
            let firstRefresh = Task { await sharing.session.refreshWorkspace() }
            try await awaitHeld()
            let secondRefresh = Task { await sharing.session.refreshWorkspace() }
            try await Task.sleep(nanoseconds: 100_000_000)
            ScriptedProtocol.releaseHeld()
            let firstResult = await firstRefresh.value
            let secondResult = await secondRefresh.value
            check(firstResult && secondResult, "Both overlapping refreshes report success")
            check(homeReads(since: mark) == 1, "Overlapping refreshes send one Home request")
            check(sharing.session.lastError == nil && sharing.session.syncWarning == nil, "Overlapping refreshes show no error or warning")
        }

        // The profile preview holds the busy lock without going through `write`.
        do {
            func profileRequests(since count: Int, _ method: String) -> [URLRequest] {
                ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/profile") && $0.httpMethod == method }
            }
            func previewRequests(since count: Int) -> [URLRequest] {
                ScriptedProtocol.requests().dropFirst(count).filter { $0.url!.path.hasSuffix("/profile/preview") }
            }
            let draft = RegistrationDraft()

            // Held open: other saves are refused, an earlier error stays, and a 401 only sets the error.
            let (saver, saverMemory) = try await signedInState()
            saver.session.report(BackendError.server(500, "Seeded"))
            let seeded = saver.session.lastError
            var mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue(path: "profile/preview", [.held(401, Data(#"{"message":"Expired"}"#.utf8))])
            let previewSave = Task { await saver.profile.save(draft) }
            try await awaitHeld()
            check(saver.session.isBusy && saver.session.lastError == seeded, "The preview holds the busy lock and keeps an earlier error")
            let heldCreate = await saver.clientsStore.create(id: UUID(), name: "Held", phone: "+77000000003", note: "")
            let heldWrite = await saver.session.write {}
            let secondSave = await saver.profile.save(draft)
            check(!heldCreate && !heldWrite && !secondSave, "Other saves are refused while the preview runs")
            check(previewRequests(since: mark).count == 1 && !ScriptedProtocol.requests().dropFirst(mark).contains { $0.httpMethod == "POST" && $0.url!.path.hasSuffix("/clients") },
                  "A refused save sends nothing")
            ScriptedProtocol.releaseHeld()
            check(!(await previewSave.value) && !saver.session.isBusy && saver.session.lastError == "Expired", "A failed preview releases the lock and shows its error")
            check(saverMemory.value != nil && saver.router.screen == .registration && saver.session.syncWarning == nil, "A preview 401 does not sign out")
            check(profileRequests(since: mark, "PUT").isEmpty && !ScriptedProtocol.requests().dropFirst(mark).contains { $0.httpMethod == "DELETE" }, "A failed preview sends no profile save and no sign-out")

            // A read in flight across a failed preview is not sent again: the preview does not count as a save.
            let (reader, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue(path: "booking-page", [.held(200, pageJSON("m-span", month: 4))])
            let spanningRead = Task { await reader.bookingSettingsStore.loadPage() }
            try await awaitHeld()
            ScriptedProtocol.enqueue(path: "profile/preview", [.response(500, boom)])
            check(!(await reader.profile.save(draft)) && reader.session.lastError == "Boom", "A failed preview returns false")
            ScriptedProtocol.releaseHeld()
            await spanningRead.value
            check(bookingPageRequests(since: mark, "GET").count == 1 && reader.bookingSettingsStore.bookingPage?.slug == "m-span", "The read is applied and sent once")

            // A read whose response arrives while the preview holds the lock is not applied: it is sent again afterwards.
            let (overlap, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue(path: "booking-page", [.held(200, pageJSON("m-early", month: 2)), .response(200, pageJSON("m-late", month: 3))])
            let overlappingRead = Task { await overlap.bookingSettingsStore.loadPage() }
            try await awaitHeld()
            ScriptedProtocol.enqueue(path: "profile/preview", [.held(500, boom)])
            let overlappingSave = Task { await overlap.profile.save(draft) }
            for _ in 0..<100 where ScriptedProtocol.heldCount < 2 { try await Task.sleep(nanoseconds: 10_000_000) }
            check(ScriptedProtocol.heldCount == 2 && overlap.session.isBusy, "The read and the preview are both in flight")
            ScriptedProtocol.releaseOldestHeld()
            try await Task.sleep(nanoseconds: 150_000_000)
            check(overlap.bookingSettingsStore.bookingPage?.slug != "m-early" && bookingPageRequests(since: mark, "GET").count == 1,
                  "A response that arrives during the preview is not applied and not yet sent again")
            ScriptedProtocol.releaseHeld()
            _ = await overlappingSave.value
            await overlappingRead.value
            check(bookingPageRequests(since: mark, "GET").count == 2 && overlap.bookingSettingsStore.bookingPage?.slug == "m-late",
                  "The read is sent again once the lock clears and its fresh response is applied")

            // A confirmed save sends the previewed body to the confirmed token, takes the server's profile and re-reads Home.
            let (confirming, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            var confirmedDraft = RegistrationDraft()
            confirmedDraft.firstName = "Saved"
            let confirmedBody = try JSONEncoder().encode(try BackendProfile(confirmedDraft))
            ScriptedProtocol.enqueue(path: "profile/preview", [.response(200, try JSONSerialization.data(withJSONObject: ["token": "tok", "affected": []] as [String: Any]))])
            ScriptedProtocol.enqueue(path: "profile", [.response(200, try JSONSerialization.data(withJSONObject: ["profile": try JSONSerialization.jsonObject(with: confirmedBody)]))])
            ScriptedProtocol.enqueue([.response(200, try home())])
            check(await confirming.profile.save(confirmedDraft) && confirming.profile.draft.firstName == "Saved", "A confirmed save takes the server's profile")
            let puts = profileRequests(since: mark, "PUT")
            check(puts.count == 1 && puts[0].url!.query == "confirmationToken=tok" && previewRequests(since: mark).count == 1, "The save is sent once, with the preview's token")
            check(try body(puts[0]) as NSDictionary == (try JSONSerialization.jsonObject(with: confirmedBody) as! NSDictionary), "The save sends the same body as the preview")
            check(homeReads(since: mark) >= 1, "Home is re-read after the save")

            // Add service: nothing added sends nothing; a saved profile that lacks the service offers nothing to select.
            let (adding, _) = try await signedInState()
            let kept = MockService(name: "Kept", duration: "30 мин", price: "1 000 ₸")
            let addedService = MockService(name: "Added", duration: "30 мин", price: "2 000 ₸")
            adding.profile.draft.services = [kept]
            let servicesBefore = adding.newAppointmentViewModel.profileServices
            mark = ScriptedProtocol.requests().count
            check(await adding.newAppointmentViewModel.saveAddedService(before: servicesBefore) == .unchanged && ScriptedProtocol.requests().count == mark
                  && adding.profile.draft.services == [kept], "Nothing added sends no request and keeps the services")
            adding.profile.draft.services = [kept, addedService]
            var omitted = RegistrationDraft()
            omitted.services = [kept]
            let omittedProfile = try JSONSerialization.jsonObject(with: JSONEncoder().encode(try BackendProfile(omitted)))
            ScriptedProtocol.enqueue(path: "profile/preview", [.response(200, try JSONSerialization.data(withJSONObject: ["token": "tok", "affected": []] as [String: Any]))])
            ScriptedProtocol.enqueue(path: "profile", [.response(200, try JSONSerialization.data(withJSONObject: ["profile": omittedProfile]))])
            ScriptedProtocol.enqueue([.response(200, try home())])
            check(await adding.newAppointmentViewModel.saveAddedService(before: servicesBefore) == .saved(selectable: nil) && adding.profile.draft.services.map(\.id) == [kept.id],
                  "A saved profile without the added service offers nothing to select")

            // A read started during the preview waits for it.
            let (waiting, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            ScriptedProtocol.enqueue(path: "profile/preview", [.held(500, boom)])
            let waitingSave = Task { await waiting.profile.save(draft) }
            try await awaitHeld()
            ScriptedProtocol.enqueue(path: "booking-page", [.response(200, pageJSON("m-wait", month: 5))])
            let waitingRead = Task { await waiting.bookingSettingsStore.loadPage() }
            try await Task.sleep(nanoseconds: 150_000_000)
            check(bookingPageRequests(since: mark, "GET").isEmpty, "A read waits for the preview")
            ScriptedProtocol.releaseHeld()
            _ = await waitingSave.value
            await waitingRead.value
            check(bookingPageRequests(since: mark, "GET").count == 1 && waiting.bookingSettingsStore.bookingPage?.slug == "m-wait", "The waiting read is sent once afterwards and applied")

            // Clients affected by the address change are decided on with the lock released.
            let (deciding, _) = try await signedInState()
            mark = ScriptedProtocol.requests().count
            let impact: [String: Any] = ["id": UUID().uuidString, "clientId": UUID().uuidString, "clientName": "Affected", "start": BackendDate.string(Date().addingTimeInterval(86_400))]
            ScriptedProtocol.enqueue(path: "profile/preview", [.response(200, try JSONSerialization.data(withJSONObject: ["token": "tok", "affected": [impact]] as [String: Any]))])
            let decision = Task { await deciding.profile.save(draft) }
            for _ in 0..<100 where deciding.profile.pendingAddressChange == nil { try await Task.sleep(nanoseconds: 5_000_000) }
            check(deciding.profile.pendingAddressChange != nil && !deciding.session.isBusy, "The address decision waits with the lock released")
            check(!(await deciding.profile.save(draft)), "A second profile save is refused while a decision is pending")
            deciding.profile.resolveAddressChange(false)
            check(!(await decision.value) && deciding.profile.profileSaveCancelled && profileRequests(since: mark, "PUT").isEmpty, "Declining cancels the save without sending it")
        }

        // Derived values: waiting order with a cancelled row excluded, and the last visit with a note.
        let (derived, _) = try await signedInState()
        let derivedStore = derived.bookingsStore
        let pa = UUID(), pb = UUID(), pc = UUID()
        try await loadRequests(derived, [requestEvent(pa, hours: 48), requestEvent(pb, hours: 24), requestEvent(pc, hours: 30, status: "cancelled")])
        check(derivedStore.pendingBookings.map(\.id) == [pb, pa], "Waiting bookings are earliest first and exclude cancelled ones")
        check(derivedStore.appointmentStatus(derivedStore.booking(id: pa)!) == .pending && derivedStore.appointmentStatus(derivedStore.booking(id: pc)!) == .cancelled,
              "A waiting request reads as pending and a cancelled one as cancelled")
        let target = UUID(), older = UUID(), oldest = UUID(), plain = UUID(), dropped = UUID(), missed = UUID(), stranger = UUID(), later = UUID()
        try await loadRequests(derived, [visitEvent(target, hoursAgo: 10, note: "Target"), visitEvent(older, hoursAgo: 30, note: "Older"), visitEvent(oldest, hoursAgo: 50, note: "Oldest"),
                                         visitEvent(plain, hoursAgo: 20), visitEvent(dropped, hoursAgo: 25, status: "cancelled", note: "Cancelled"),
                                         visitEvent(missed, hoursAgo: 22, status: "no_show", note: "Missed"), visitEvent(stranger, hoursAgo: 15, phone: "+77000000009", note: "Other"),
                                         visitEvent(later, hoursAgo: 5, note: "Later")])
        check(derivedStore.lastNotedVisit(before: derivedStore.booking(id: target)!)?.id == older,
              "The last noted visit is the latest earlier completed visit of the same client that has a note")

        let instant = BackendDate.parse("2026-09-15T22:30:00.000Z")!
        check(BackendDate.day(instant) == "2026-09-16" && BookingCalendar.minuteOfDay(instant) == 210, "Business dates use Almaty regardless of the device timezone")
        print("iOS network failures: offline restore, rejected writes, ambiguous retry, save/refresh distinction, session expiry and Almaty timezone passed")
    }
}
