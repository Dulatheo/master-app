import Foundation

private final class ScriptedProtocol: URLProtocol {
    enum Step { case response(Int, Data), failure }
    private static let lock = NSLock()
    private static var steps: [Step] = []
    private static var captured: [URLRequest] = []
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
        let step = Self.steps.isEmpty ? Step.failure : Self.steps.removeFirst()
        Self.lock.unlock()
        switch step {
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

@main
struct BackendTransportTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }
    @MainActor
    static func main() async throws {
        let url = URL(string: "http://127.0.0.1:39999/v1")!
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ScriptedProtocol.self]
        let session = URLSession(configuration: configuration)
        for address in ["http://MacBook-Pro-Dulat.local:3000/v1", "http://192.168.1.10:3000/v1", "http://10.0.0.2:3000/v1", "http://172.16.0.2:3000/v1"] {
            let local = BackendClient(baseURL: URL(string: address), session: session, store: MemorySession())
            ScriptedProtocol.enqueue([.response(200, Data("{}".utf8))])
            let _: EmptyResponse = try await local.send("auth/request-code", method: "POST", body: ["phone": "+77000000001"], authenticated: false)
            check(ScriptedProtocol.requests().last?.url?.absoluteString.hasPrefix(address) == true, "Debug iPhone accepts an explicitly configured local server")
        }
        for address in ["http://example.com/v1", "http://8.8.8.8/v1", "http://172.32.1.2/v1", "http://192.168.1.10.example.com/v1"] {
            let external = BackendClient(baseURL: URL(string: address), session: session, store: MemorySession())
            do {
                let _: EmptyResponse = try await external.send("auth/request-code", method: "POST", body: ["phone": "+77000000001"], authenticated: false)
                fatalError("Public HTTP must remain disallowed")
            } catch BackendError.configuration { }
        }
        let store = MemorySession()
        let masterID = UUID()
        store.value = StoredSession(token: String(repeating: "a", count: 43), expiresAt: Date().addingTimeInterval(3600), masterID: masterID)
        let api = BackendClient(baseURL: url, session: session, store: store)
        let state = AppState(backend: api)
        let id = UUID()
        let contact: [String: Any] = ["id": id.uuidString, "name": "Retry client", "phone": "+77000000003", "note": ""]
        func snapshot(clients: [[String: Any]]) throws -> Data {
            try JSONSerialization.data(withJSONObject: ["master": ["id": masterID.uuidString, "phone": "+77000000001", "profileComplete": false, "profile": [:]] as [String: Any],
                "clients": clients, "events": [], "closedDays": []])
        }
        ScriptedProtocol.enqueue([.failure])
        await state.restoreSession()
        check(state.isRestoringSession && state.startupError != nil && store.value != nil, "An offline startup preserves the session and offers retry")
        ScriptedProtocol.enqueue([.response(200, try snapshot(clients: []))])
        await state.restoreSession()
        check(!state.isRestoringSession && state.clients.isEmpty, "Retrying startup loads real data")

        ScriptedProtocol.enqueue([.failure])
        check(!(await state.saveClient(id: id, name: "Retry client", phone: "+77000000003", note: "")), "Transport failure is not shown as saved")
        check(state.clients.isEmpty, "Failed writes do not optimistically enter the roster")
        let created = try JSONSerialization.data(withJSONObject: ["id": id.uuidString])
        ScriptedProtocol.enqueue([.response(201, created), .failure])
        check(await state.saveClient(id: id, name: "Retry client", phone: "+77000000003", note: ""), "Confirmed write succeeds even if the following refresh fails")
        check(state.clients.count == 1 && state.syncWarning != nil, "Confirmed data stays visible with a refresh warning")
        let writes = ScriptedProtocol.requests().filter { $0.httpMethod == "POST" && $0.url?.lastPathComponent == "clients" }
        check(writes.count == 2, "Exactly two attempts were made")
        let first = try JSONSerialization.jsonObject(with: writes[0].httpBody!) as! [String: Any]
        let second = try JSONSerialization.jsonObject(with: writes[1].httpBody!) as! [String: Any]
        check(first["requestId"] as? String == second["requestId"] as? String, "Unchanged retries reuse their idempotency key")
        ScriptedProtocol.enqueue([.response(200, try snapshot(clients: [contact]))])
        check(await state.refreshWorkspace(), "Manual refresh succeeds")
        check(state.syncWarning == nil && state.clients.count == 1, "Refresh clears the warning without duplicate clients")

        ScriptedProtocol.enqueue([.response(409, Data(#"{"message":"Conflict"}"#.utf8))])
        check(!(await state.saveClient(id: UUID(), name: "Rejected", phone: "+77000000004", note: "")), "Server conflicts are surfaced")
        check(state.clients.count == 1, "Rejected writes do not alter existing data")
        ScriptedProtocol.enqueue([.response(401, Data(#"{"message":"Expired"}"#.utf8))])
        check(!(await state.refreshWorkspace()), "Expired server session is detected")
        check(store.value == nil && state.screen == .auth && state.clients.isEmpty, "Expired credentials and private state are cleared together")

        let instant = BackendDate.parse("2026-09-15T22:30:00.000Z")!
        check(BackendDate.day(instant) == "2026-09-16" && BookingCalendar.minuteOfDay(instant) == 210, "Business dates use Almaty regardless of the device timezone")
        print("iOS network failures: offline restore, rejected writes, ambiguous retry, save/refresh distinction, session expiry and Almaty timezone passed")
    }
}
