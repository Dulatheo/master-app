import Foundation

// Host-test substitute for the UIKit-backed registration draft. Cancellation
// tests compile the real AppState; images and registration UI are out of scope.
// Do not add this file to the app target.
struct RegistrationDraft {
    var services: [MockService] = []
    var selectedWeekdays: Set<Int> = Set(0..<7)
    var workStart = BookingCalendar.date(on: Date(), minute: 540)!
    var workEnd = BookingCalendar.date(on: Date(), minute: 1200)!
    var breakStart = BookingCalendar.date(on: Date(), minute: 840)!
    var breakEnd = BookingCalendar.date(on: Date(), minute: 900)!
}
