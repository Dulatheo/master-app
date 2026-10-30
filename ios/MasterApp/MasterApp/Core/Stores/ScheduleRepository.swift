import Foundation

/// The schedule's days, closed days, free slots and the saves on them, in feature terms.
/// Reads go through `RequestCoordinator.read`; callers wrap saves in `RequestCoordinator.write`.
@MainActor
protocol ScheduleRepository: AnyObject {
    /// One day's bookings and breaks. A response made stale by a save, a newer read or another session throws `CancellationError`.
    func day(_ key: String) async throws -> DayPage
    /// Every closed day of the master.
    func closedDays() async throws -> ClosedDaysPage
    /// Free starts of a visit of [minutes] on [day] ("YYYY-MM-DD"); with [buffer], the break after it has to be free too.
    func availability(day: String, minutes: Int, buffer: Int) async throws -> AvailabilityPage
    /// Creates a break and returns its id.
    func createBreak(start: Date, minutes: Int) async throws -> UUID
    /// Closes or reopens a day ("YYYY-MM-DD").
    func setClosed(day: String, closed: Bool) async throws
}

final class BackendScheduleRepository: ScheduleRepository {
    private let backend: BackendClient
    private unowned let requests: RequestCoordinator

    init(backend: BackendClient, requests: RequestCoordinator) {
        self.backend = backend
        self.requests = requests
    }

    func day(_ key: String) async throws -> DayPage {
        try await requests.read("days/\(key)")
    }

    func closedDays() async throws -> ClosedDaysPage {
        try await requests.read("closed-days")
    }

    func availability(day: String, minutes: Int, buffer: Int) async throws -> AvailabilityPage {
        try await requests.read("availability?day=\(day)&minutes=\(minutes)&buffer=\(buffer)")
    }

    func createBreak(start: Date, minutes: Int) async throws -> UUID {
        let result: CreatedID = try await backend.create("breaks", body: CreateBreakRequest(start: BackendDate.string(start), minutes: minutes))
        return result.id
    }

    func setClosed(day: String, closed: Bool) async throws {
        let _: EmptyResponse = try await backend.send("closed-days/\(day)", method: "PUT", body: ["closed": closed])
    }
}
