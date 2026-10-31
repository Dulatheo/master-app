import Foundation

/// Host-side checks of PromotionsStore: the mock session's rules, the derived lists, and the
/// store and ViewModel over an in-memory repository. Request coordination (stale reads, paths and
/// bodies) is pinned through the real BackendClient in BackendTransportTests.
@main
struct PromotionsStoreTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private static func input(_ name: String, from start: String, to end: String, kind: String = "percent", value: Int = 10) -> PromotionInput {
        PromotionInput(name: name, kind: kind, value: value, startsOn: start, endsOn: end)
    }

    private static func promotion(_ name: String, from start: String, to end: String, stopped: Bool = false, id: UUID = UUID()) -> Promotion {
        Promotion(id: id, name: name, kind: "percent", value: 10, startsOn: start, endsOn: end, stopped: stopped)
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        BookingCalendar.calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
    }

    @MainActor
    static func main() async {
        // Mock session: memory only, never busy-locked, never failing.
        let state = AppDependencies()
        let mock = state.promotionsStore
        await mock.load()
        check(mock.promotions.isEmpty, "The mock session starts without promotions")

        check(await mock.save(id: nil, input("Autumn", from: "2026-05-01", to: "2026-05-31")), "The mock saves")
        let autumn = mock.promotions[0]
        check(mock.promotions.count == 1 && !autumn.stopped && autumn.name == "Autumn", "A saved promotion is added, not stopped")
        check(await mock.save(id: nil, input("Spring", from: "2026-03-01", to: "2026-03-31")), "The mock saves a second one")
        check(await mock.save(id: autumn.id, input("Autumn+", from: "2026-05-01", to: "2026-06-15", value: 20)), "The mock edits")
        check(mock.promotions.map(\.name) == ["Spring", "Autumn+"] && mock.promotions[1].id == autumn.id, "An edit replaces the item and moves it to the end")
        check(await mock.stop(autumn.id) && mock.promotions[1].stopped, "Stop marks the promotion stopped")
        check(await mock.stop(UUID()) && mock.promotions.count == 2, "Stopping an unknown promotion succeeds and changes nothing")
        check(await mock.delete(UUID()) && mock.promotions.count == 2, "Deleting an unknown promotion succeeds and changes nothing")
        check(await mock.delete(autumn.id) && mock.promotions.map(\.name) == ["Spring"], "Delete removes the promotion")

        // The mock ignores the busy lock and the shared error.
        state.session.report(CancellationError())
        let shownError = state.session.lastError
        check(shownError != nil, "An error is showing")
        let holding = Task { await state.session.write { try await Task.sleep(nanoseconds: 300_000_000) } }
        for _ in 0..<100 where !state.session.isBusy { try? await Task.sleep(nanoseconds: 5_000_000) }
        check(state.session.isBusy, "A save holds the busy lock")
        state.session.report(CancellationError())
        let heldError = state.session.lastError
        let busyBefore = mock.promotions.count
        check(await mock.save(id: nil, input("Busy", from: "2026-05-01", to: "2026-05-31")), "A mock save succeeds while busy")
        check(await mock.stop(mock.promotions[0].id), "A mock stop succeeds while busy")
        check(await mock.delete(mock.promotions[0].id), "A mock delete succeeds while busy")
        check(mock.promotions.count == busyBefore && state.session.isBusy && state.session.lastError == heldError, "The mock leaves the busy lock and the error alone")
        _ = await holding.value

        // Sign-out empties the list and keeps the master's today.
        check(await mock.save(id: nil, input("Keep", from: "2026-05-01", to: "2026-05-31")), "The mock saves before sign-out")
        let todayBefore = mock.today
        state.session.logOut()
        check(mock.promotions.isEmpty && mock.today == todayBefore, "Sign-out empties the list and keeps today")

        // Remote store over an in-memory repository: derived lists and failures.
        let repository = FakePromotionsRepository()
        let requests = AppDependencies()
        let store = PromotionsStore(repository: repository, requests: requests.session, isRemote: true)
        let active = promotion("Active", from: "2026-05-01", to: "2026-05-31", id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!)
        let sameStart = promotion("Same start", from: "2026-05-01", to: "2026-05-20", id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
        let planned = promotion("Planned", from: "2026-06-01", to: "2026-06-30")
        let finished = promotion("Finished", from: "2026-04-01", to: "2026-04-30")
        let stopped = promotion("Stopped", from: "2026-05-01", to: "2026-05-31", stopped: true)
        repository.page = PromotionsPage(items: [active, sameStart, planned, finished, stopped], today: "2026-05-10")
        check(store.promotions.isEmpty, "Nothing is loaded before the first read")
        await store.load()
        check(store.promotions.count == 5 && store.today == "2026-05-10", "A load sets the promotions and the master's today")
        check(store.activeCount == 2, "Only running, unstopped promotions are active")
        check(store.promotions(on: date(2026, 5, 10)).map(\.name) == ["Same start", "Active"], "A day lists covering promotions, earlier start then id first")
        check(store.promotions(on: date(2026, 5, 31)).map(\.name) == ["Active"], "The last day of a period is covered")
        check(store.promotions(on: date(2026, 6, 1)).map(\.name) == ["Planned"], "The first day of a period is covered")
        check(store.promotions(on: date(2026, 4, 15)).map(\.name) == ["Finished"], "A stopped promotion covers no day, a finished one only its own days")

        let viewModel = PromotionsViewModel(store: store)
        check(!viewModel.isEmpty, "The ViewModel sees the loaded list")
        check(viewModel.items(.active).map(\.name) == ["Active", "Same start"], "Active items sort by start, keeping the stored order for ties")
        check(viewModel.items(.planned).map(\.name) == ["Planned"], "Planned items are grouped")
        check(viewModel.items(.finished).map(\.name) == ["Finished", "Stopped"], "Finished includes stopped promotions")

        // Failures leave the list alone and show the shared error.
        requests.session.report(CancellationError())
        repository.fails = true
        check(!(await store.save(id: nil, input("New", from: "2026-05-01", to: "2026-05-31"))), "A failed save reports failure")
        check(!(await store.stop(active.id)), "A failed stop reports failure")
        check(!(await store.delete(active.id)), "A failed delete reports failure")
        check(store.promotions.count == 5 && !store.promotions.contains { $0.stopped && $0.id == active.id }, "Failed writes leave the list unchanged")
        check(requests.session.lastError != nil, "A failed write shows the shared error")
        _ = await requests.session.write {}
        check(requests.session.lastError == nil, "The error is cleared before the read")
        await store.load()
        check(store.promotions.count == 5 && store.today == "2026-05-10", "A failed read keeps the list and today")
        check(requests.session.lastError != nil, "A failed read shows the shared error")
        repository.fails = false
        repository.cancels = true
        await store.load()
        check(store.promotions.count == 5 && store.today == "2026-05-10", "A cancelled read changes nothing")
        repository.cancels = false

        // Confirmed writes.
        check(await store.save(id: nil, input("New", from: "2026-07-01", to: "2026-07-31")), "A confirmed save succeeds")
        check(store.promotions.last?.name == "New" && store.promotions.count == 6, "A new promotion is appended")
        check(await store.save(id: active.id, input("Active renamed", from: "2026-05-01", to: "2026-05-31")), "A confirmed edit succeeds")
        check(store.promotions.last?.id == active.id && store.promotions.count == 6, "An edited promotion moves to the end without duplicating")
        check(await store.stop(planned.id), "A confirmed stop succeeds")
        check(store.promotions.first { $0.id == planned.id }?.stopped == true, "A stop replaces the item with the server's copy")
        check(await store.delete(finished.id) && !store.promotions.contains { $0.id == finished.id }, "A confirmed delete removes the item")

        store.reset()
        check(store.promotions.isEmpty && store.today == "2026-05-10", "Reset empties the list and keeps today")

        print("Promotions: mock session, derived lists, failures, saves and ViewModel groups passed")
    }
}

/// Answers like the server, and can fail or cancel.
@MainActor
private final class FakePromotionsRepository: PromotionsRepository {
    struct Failure: Error {}
    var page = PromotionsPage(items: [], today: "2026-05-10")
    var fails = false
    var cancels = false
    private var items: [Promotion] { page.items }

    func list() async throws -> PromotionsPage {
        if cancels { throw CancellationError() }
        if fails { throw Failure() }
        return page
    }

    func save(id: UUID?, _ input: PromotionInput) async throws -> Promotion {
        if fails { throw Failure() }
        return Promotion(id: id ?? UUID(), name: input.name, kind: input.kind, value: input.value,
                         startsOn: input.startsOn, endsOn: input.endsOn, stopped: false)
    }

    func stop(_ id: UUID) async throws -> Promotion {
        if fails { throw Failure() }
        var promotion = items.first { $0.id == id }!
        promotion.stopped = true
        return promotion
    }

    func delete(_ id: UUID) async throws {
        if fails { throw Failure() }
    }
}
