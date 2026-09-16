import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Everything the Registration flow collects, in one place. Backing every
/// step's fields with a single struct on `AppState` (rather than each
/// step's own local `@State`) means the data survives a step's view being
/// torn down and rebuilt -- which matters once the pager stops keeping
/// all 5 steps alive at once (see `RegistrationView`). AppState saves the
/// profile through the API after confirmation; photo uploads are pending.
struct RegistrationDraft {
    // About you
    var hasPhoto = false
    #if canImport(UIKit)
    var avatarImage: UIImage?
    #endif
    var firstName = ""
    var lastName = ""
    var email = ""
    var dateOfBirth: Date?

    // My work
    var specialization: String?
    var customSpecializations: [String] = []
    var experienceIndex: Int?
    #if canImport(UIKit)
    var portfolioImages: [UIImage] = []
    #endif

    // Workplace
    var city = ""
    var region = ""
    var address = ""
    var apartment = ""
    var floor = ""
    var entrance = ""
    var additionalInfo = ""

    // My services
    var services: [MockService] = []
    var customServiceNames: [String] = []
    var customDurations: [String] = []

    // Working hours
    var selectedWeekdays: Set<Int> = [0, 1, 2, 3, 4]
    var workStart = RegistrationDraft.defaultTime(10, 0)
    var workEnd = RegistrationDraft.defaultTime(20, 0)
    var breakStart = RegistrationDraft.defaultTime(14, 0)
    var breakEnd = RegistrationDraft.defaultTime(15, 0)

    static func defaultTime(_ hour: Int, _ minute: Int) -> Date {
        BookingCalendar.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }
}
