import Foundation

/// Everything the Registration flow collects, in one place. Backing every
/// step's fields with a single struct on `ProfileStore` (rather than each
/// step's own local `@State`) means the data survives a step's view being
/// torn down and rebuilt -- which matters once the pager stops keeping
/// all 4 steps alive at once (see `RegistrationView`). ProfileStore saves the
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

    var workplaces: [Workplace]?
    var defaultWorkplaceId: UUID?
    var workIntervals: [WorkInterval]?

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

struct Workplace: Codable, Equatable, Identifiable {
    var id = UUID()
    var name = ""
    var city = ""
    var region = ""
    var address = ""
    var apartment = ""
    var floor = ""
    var entrance = ""
    var additionalInfo = ""
    var label: String { [name, city, address, apartment].filter { !$0.isEmpty }.joined(separator: ", ") }
    func fields(_ draft: RegistrationDraft) -> RegistrationDraft {
        var result = draft
        result.city=city; result.region=region; result.address=address; result.apartment=apartment
        result.floor=floor; result.entrance=entrance; result.additionalInfo=additionalInfo
        return result
    }
}
struct WorkInterval: Codable, Equatable, Identifiable {
    var id = UUID()
    var weekday = 0
    var date: String?
    var start = 540
    var end = 1080
    var workplaceId: UUID
}
struct AddressImpact: Decodable, Identifiable {
    var id: UUID
    var clientId: UUID
    var clientName: String
    var start: Date
    var oldWorkplace: Workplace?
    var newWorkplace: Workplace?
}
struct AddressPreview: Decodable {
    var token: String
    var affected: [AddressImpact]
}
extension RegistrationDraft {
    /// Rebuild only edited weekdays; date-specific exceptions and other weekdays keep their IDs and addresses.
    mutating func updateWeeklyIntervals(addresses: [Int: UUID], days: Set<Int>? = nil) {
        let editedDays = days ?? Set(0..<7)
        let previous = workIntervals ?? []
        var updated = previous.filter { $0.date != nil || !editedDays.contains($0.weekday) }
        let pauseStart = BookingCalendar.minuteOfDay(breakStart)
        let pauseEnd = BookingCalendar.minuteOfDay(breakEnd)
        for day in selectedWeekdays.intersection(editedDays).sorted() {
            guard let placeID = addresses[day] else { continue }
            let hours = hours(on: day)
            let start = BookingCalendar.minuteOfDay(hours.start)
            let endMinute = BookingCalendar.minuteOfDay(hours.end)
            let end = endMinute == 0 ? 1440 : endMinute
            let spans = pauseEnd > pauseStart ? [(start, min(end, pauseStart)), (max(start, pauseEnd), end)] : [(start, end)]
            for (opening, closing) in spans where closing > opening {
                let existing = previous.first { $0.date == nil && $0.weekday == day && $0.start == opening && $0.end == closing }
                updated.append(WorkInterval(id: existing?.id ?? UUID(), weekday: day, start: opening, end: closing, workplaceId: placeID))
            }
        }
        workIntervals = updated
    }

    func intervals(on date: Date) -> [WorkInterval] {
        let day = BackendDate.day(date)
        let all = workIntervals ?? []
        let exceptions = all.filter { $0.date == day }
        let weekday = (BookingCalendar.calendar.component(.weekday, from: date) + 5) % 7
        return (exceptions.isEmpty ? all.filter { $0.date == nil && $0.weekday == weekday } : exceptions).sorted { $0.start < $1.start }
    }
    func workplace(at date: Date, minutes: Int) -> Workplace? {
        let minute = BookingCalendar.minuteOfDay(date)
        let interval = intervals(on: date).first { minute >= $0.start && minute + minutes <= $0.end }
        return workplaces?.first { $0.id == interval?.workplaceId }
    }
}
