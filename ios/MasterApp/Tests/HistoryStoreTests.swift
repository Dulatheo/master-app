import Foundation

/// A history repository that records its requests and answers from a script. A load can be held
/// at the request, to change the store's state while it is in flight.
@MainActor
private final class StubHistoryRepository: HistoryRepository {
    struct Call: Equatable {
        var period: HistoryPeriod
        var filter: HistoryFilter
        var cursor: String?
    }
    var calls: [Call] = []
    var pages: [HistoryPage] = []
    var failure: Error?
    var holdNext = false
    var gate: CheckedContinuation<Void, Never>?

    func page(period: HistoryPeriod, filter: HistoryFilter, cursor: String?) async throws -> HistoryPage {
        calls.append(Call(period: period, filter: filter, cursor: cursor))
        if holdNext {
            holdNext = false
            await withCheckedContinuation { gate = $0 }
        }
        if let failure { throw failure }
        if pages.isEmpty { return try HistoryStoreTests.page([]) }
        return pages.removeFirst()
    }

    func release() {
        gate?.resume()
        gate = nil
    }
}

/// Host-side checks of HistoryStore and HistoryViewModel over an in-memory repository: the mock
/// session's rules, paging, stale loads and what a sign-out keeps. Requests through the real
/// BackendClient (paths, refreshes after saves, 401) are pinned in BackendTransportTests.
@main
struct HistoryStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private static func event(_ id: UUID) -> [String: Any] {
        let start = Date().addingTimeInterval(-3 * 3600)
        return ["id": id.uuidString, "kind": "booking", "clientName": "Client", "clientPhone": "+77000000003",
                "start": BackendDate.string(start), "end": BackendDate.string(start.addingTimeInterval(3600)),
                "services": [["id": UUID().uuidString, "name": "Cut", "minutes": 60, "priceMinor": 500_000]] as [[String: Any]],
                "note": "", "remindClient": false, "status": "completed"]
    }

    static func page(_ ids: [UUID], cursor: String? = nil, month: Int = 0, done: Int = 0, cancelled: Int = 0, revenue: Int = 0) throws -> HistoryPage {
        var json: [String: Any] = ["items": ids.map(event), "monthDone": month,
                                   "stats": ["done": done, "cancelled": cancelled, "revenue": revenue]]
        if let cursor { json["nextCursor"] = cursor }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string = try decoder.singleValueContainer().decode(String.self)
            guard let date = BackendDate.parse(string) else { throw BackendError.invalidResponse }
            return date
        }
        return try decoder.decode(HistoryPage.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private static func booking(_ id: UUID, hoursAgo: Int, price: Int = 6000) -> Booking {
        Booking(id: id, clientName: "Client", clientPhone: "+77000000003", start: Date().addingTimeInterval(Double(-hoursAgo) * 3600),
                services: [BookingService(name: "Cut", minutes: 60, price: price)], note: "", remindClient: false)
    }

    @MainActor
    private static func waitUntilHeld(_ repository: StubHistoryRepository) async throws {
        for _ in 0..<100 where repository.gate == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        check(repository.gate != nil, "The load is held at the request")
    }

    @MainActor
    static func main() async throws {
        // Only the request coordinator: no backend, so this is the mock session.
        let coordinator = AppDependencies()

        // Mock session: nothing is fetched; rows and totals come from the bookings themselves.
        let mock = coordinator.historyStore
        check(!mock.isRemote, "A session without a backend is not remote")
        await mock.load()
        check(mock.ids.isEmpty && !mock.isLoading && !mock.isLoaded && coordinator.session.lastError == nil, "The mock session never loads")
        let mockModel = HistoryViewModel(store: mock, bookings: coordinator.bookingsStore)
        let done = UUID(), cancelled = UUID(), missed = UUID()
        let all = [booking(done, hoursAgo: 3), booking(cancelled, hoursAgo: 6), booking(missed, hoursAgo: 9, price: 4000)]
        let mockEntries = mockModel.entries(bookings: all, cancelled: [cancelled], noShow: [missed], period: .all)
        check(mockEntries.map(\.id) == [done, cancelled, missed], "The mock session lists every booking, newest first")
        let mockTotals = mockModel.totals(of: mockEntries)
        check(mockTotals.done == 1 && mockTotals.revenue == 6000 && mockTotals.cancelled == 2,
              "Local totals: revenue is not divided, and no-shows count as cancelled")
        mockModel.loadMoreIfNeeded(after: done)
        check(!mockModel.isLoading, "The mock session never pages")

        // A remote store over the stub repository.
        let repository = StubHistoryRepository()
        let store = HistoryStore(repository: repository, requests: coordinator.session, isRemote: true, bookings: coordinator.bookingsStore)
        let model = HistoryViewModel(store: store, bookings: coordinator.bookingsStore)
        let a = UUID(), b = UUID(), c = UUID(), d = UUID()

        repository.pages = [try page([a, b], cursor: "C1", month: 4, done: 2, cancelled: 1, revenue: 1_250_000)]
        await store.load(period: .week, filter: .done)
        check(repository.calls == [.init(period: .week, filter: .done, cursor: nil)], "The first page is requested without a cursor")
        check(store.ids == [a, b] && store.cursor == "C1" && store.isLoaded && !store.isLoading, "A load sets the ids, cursor and loaded flag")
        check(coordinator.bookingsStore.bookings.map(\.id) == [a, b] && coordinator.bookingsStore.monthDone == 4, "The page is handed on for the booking list and the month's count")
        let remoteTotals = model.totals(of: [])
        check(remoteTotals.done == 2 && remoteTotals.cancelled == 1 && remoteTotals.revenue == 12_500, "Server totals are used, with revenue in whole units")

        let remoteBookings = [booking(a, hoursAgo: 3), booking(b, hoursAgo: 6), booking(c, hoursAgo: 4)]
        check(model.entries(bookings: remoteBookings, cancelled: [b], noShow: [], period: .all).map(\.id) == [a, b],
              "Only the loaded ids are listed, newest first")

        // Paging appends without duplicates; with no cursor there is no request.
        repository.pages = [try page([c, a], cursor: nil)]
        await store.load(more: true)
        check(repository.calls.last == .init(period: .week, filter: .done, cursor: "C1"), "The next page is requested with the cursor as given")
        check(store.ids == [a, b, c] && store.cursor == nil, "More appends new ids once, in server order")
        await store.load(more: true)
        check(repository.calls.count == 2, "Nothing is requested after the last page")

        // A new period empties the list before the answer arrives.
        repository.holdNext = true
        repository.pages = [try page([d], cursor: "C2")]
        let held = Task { await store.load(period: .all) }
        try await waitUntilHeld(repository)
        check(store.ids.isEmpty && store.cursor == nil && store.isLoading, "A new period clears the list and shows loading")
        check(repository.calls.last == .init(period: .all, filter: .done, cursor: nil), "The filter is kept when only the period changes")
        repository.release()
        await held.value
        check(store.ids == [d] && !store.isLoading, "The answer fills the list")

        // The same period keeps the rows while loading.
        repository.holdNext = true
        repository.pages = [try page([d, a])]
        let reload = Task { await store.load() }
        try await waitUntilHeld(repository)
        check(store.ids == [d] && store.isLoading, "A reload with the same period and filter keeps the rows")
        repository.release()
        await reload.value
        check(store.ids == [d, a], "The reload replaces the rows")

        // A refresh in the background makes an older load stale: it is dropped, silently.
        check(store.beginRefresh() == "history?period=all&filter=done&limit=20", "A refresh asks for the first page of the current period and filter")
        repository.holdNext = true
        repository.failure = URLError(.timedOut)
        let stale = Task { await store.load() }
        try await waitUntilHeld(repository)
        _ = store.beginRefresh()
        repository.release()
        await stale.value
        check(coordinator.session.lastError == nil && store.ids == [d, a], "A superseded load shows no error and changes nothing")
        repository.failure = nil

        repository.holdNext = true
        repository.pages = [try page([b])]
        let superseded = Task { await store.load() }
        try await waitUntilHeld(repository)
        _ = store.beginRefresh()
        repository.release()
        await superseded.value
        check(store.ids == [d, a], "A superseded answer is dropped")
        store.apply(try page([c], cursor: "C3", month: 9, done: 7, cancelled: 2, revenue: 100))
        check(store.ids == [c] && store.cursor == "C3" && store.stats.done == 7 && !store.isLoading && coordinator.bookingsStore.monthDone == 9,
              "A refreshed page replaces the list, cursor and totals")

        // A load dropped by a refresh whose own read then fails (the session never calls apply) must not leave the spinner on.
        repository.pages = [try page([b]), try page([], cursor: nil, done: 7, cancelled: 2, revenue: 100)]
        repository.holdNext = true
        let dropped = Task { await store.load() }
        try await waitUntilHeld(repository)
        _ = store.beginRefresh()
        repository.release()
        await dropped.value
        check(!store.isLoading, "A load dropped by a failed refresh does not keep the spinner")
        let callsBefore = repository.calls.count
        await store.load(more: true)
        check(repository.calls.count == callsBefore + 1, "Load more is not blocked after a failed refresh")

        // Errors: cancellation is silent, a failed load is reported and keeps the rows.
        repository.failure = CancellationError()
        await store.load()
        check(coordinator.session.lastError == nil && store.ids == [c] && !store.isLoading, "A cancelled load is silent")
        repository.failure = URLError(.timedOut)
        await store.load()
        check(coordinator.session.lastError != nil && store.ids == [c] && !store.isLoading, "A failed load is reported and keeps the rows")
        repository.failure = nil

        // Sign-out empties the list and the loaded flag; the totals stay.
        store.reset()
        check(store.ids.isEmpty && store.cursor == nil && !store.isLoaded && !store.isLoading && store.stats.done == 7,
              "Reset empties the list and keeps the totals")

        // Load more starts near the end of the list only.
        let rows = (0..<12).map { _ in UUID() }
        let pager = StubHistoryRepository()
        pager.pages = [try page(rows, cursor: "X"), try page([], cursor: nil)]
        let pagedStore = HistoryStore(repository: pager, requests: coordinator.session, isRemote: true, bookings: coordinator.bookingsStore)
        let pagedModel = HistoryViewModel(store: pagedStore, bookings: coordinator.bookingsStore)
        await pagedStore.load()
        pagedModel.loadMoreIfNeeded(after: rows[2])
        pagedModel.loadMoreIfNeeded(after: UUID())
        try await Task.sleep(nanoseconds: 50_000_000)
        check(pager.calls.count == 1, "Rows far from the end and unknown rows do not load more")
        pagedModel.loadMoreIfNeeded(after: rows[3])
        try await Task.sleep(nanoseconds: 50_000_000)
        check(pager.calls.count == 2 && pager.calls[1].cursor == "X", "The ninth row from the end loads the next page")

        print("HistoryStoreTests passed")
    }
}
