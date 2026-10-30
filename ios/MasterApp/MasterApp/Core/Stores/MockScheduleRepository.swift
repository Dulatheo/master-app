import Foundation

/// For previews and the mock session: nothing is fetched or saved; the store changes its own state.
final class MockScheduleRepository: ScheduleRepository {
    func day(_ key: String) async throws -> DayPage { DayPage(day: key, events: [], closed: false) }

    func closedDays() async throws -> ClosedDaysPage { ClosedDaysPage(days: []) }

    func availability(day: String, minutes: Int, buffer: Int) async throws -> AvailabilityPage { AvailabilityPage(starts: []) }

    func createBreak(start: Date, minutes: Int) async throws -> UUID { UUID() }

    func setClosed(day: String, closed: Bool) async throws {}
}
