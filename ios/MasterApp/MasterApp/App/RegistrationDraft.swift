import Foundation

/// Everything the Registration flow collects, in one place. Backing every
/// step's fields with a single struct on `AppState` (rather than each
/// step's own local `@State`) means the data survives a step's view being
/// torn down and rebuilt -- which matters once the pager stops keeping
/// all 4 steps alive at once (see `RegistrationView`). AppState saves the
/// profile and photos through the API after confirmation.
struct RegistrationDraft: Equatable {
    // About you
    var photos = ProfilePhotos()
    var firstName = ""
    var lastName = ""
    var email = ""
    var dateOfBirth: Date?

    // Legacy metadata retained for API compatibility.
    var specialization: String?
    var experienceIndex: Int?

    // Workplace. Both come from the location picker; region stays empty for
    // cities of republican significance.
    var city = ""
    var region = ""
    var address = ""
    var apartment = ""
    var floor = ""
    var entrance = ""
    var additionalInfo = ""

    // My services
    var services: [MockService] = []
    var customDurations: [String] = []

    // Working hours
    var selectedWeekdays: Set<Int> = [0, 1, 2, 3, 4]
    var workStart = RegistrationDraft.defaultTime(10, 0)
    var workEnd = RegistrationDraft.defaultTime(20, 0)
    var breakStart = RegistrationDraft.defaultTime(14, 0)
    var breakEnd = RegistrationDraft.defaultTime(15, 0)
    /// Weekdays (Monday = 0) whose hours differ from workStart/workEnd.
    /// Empty when the master works the same hours every day.
    var dayHours: [Int: DayHours] = [:]

    func hours(on weekday: Int) -> DayHours {
        dayHours[weekday] ?? DayHours(start: workStart, end: workEnd)
    }

    static func defaultTime(_ hour: Int, _ minute: Int) -> Date {
        BookingCalendar.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }
}

struct DayHours: Equatable {
    var start: Date
    var end: Date
}
