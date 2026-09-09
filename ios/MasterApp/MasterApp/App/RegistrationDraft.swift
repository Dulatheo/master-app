import UIKit

/// Everything the Registration flow collects, in one place. Backing every
/// step's fields with a single struct on `AppState` (rather than each
/// step's own local `@State`) means the data survives a step's view being
/// torn down and rebuilt -- which matters once the pager stops keeping
/// all 5 steps alive at once (see `RegistrationView`). In-memory only,
/// like the rest of the mock data; nothing here persists between launches.
///
/// **Data residency:** this is the master's own profile, and most of it
/// is their personal data under Kazakhstan's Personal Data Law (No.
/// 94-V) -- a real backend record for it needs to live in a
/// Kazakhstan-hosted database, not directly in AWS. The per-section
/// comments below call out which fields that applies to; the rest is
/// business/catalog data (specialization, services offered, working
/// hours) with no residency requirement of its own.
struct RegistrationDraft {
    // About you -- PII: name, email, date of birth, avatar photo.
    var hasPhoto = false
    var avatarImage: UIImage?
    var firstName = ""
    var lastName = ""
    var email = ""
    var dateOfBirth: Date?

    // My work -- business/professional info (specialization, years of
    // experience, portfolio photos of past work), not personal data on
    // its own.
    var specialization: String?
    var customSpecializations: [String] = []
    var experienceIndex: Int?
    var portfolioImages: [UIImage] = []

    // Workplace -- PII: this is often the master's own address (many
    // masters here work independently, not out of a public salon), so
    // treat it the same as the "About you" fields above.
    var city = ""
    var region = ""
    var address = ""
    var apartment = ""
    var floor = ""
    var entrance = ""
    var additionalInfo = ""

    // My services -- non-PII service catalog (what's offered, at what
    // price), not tied to any one client.
    var services: [MockService] = []
    var customServiceNames: [String] = []
    var customDurations: [String] = []

    // Working hours -- non-PII operational data.
    var selectedWeekdays: Set<Int> = [0, 1, 2, 3, 4]
    var workStart = RegistrationDraft.defaultTime(10, 0)
    var workEnd = RegistrationDraft.defaultTime(20, 0)
    var breakStart = RegistrationDraft.defaultTime(14, 0)
    var breakEnd = RegistrationDraft.defaultTime(15, 0)

    static func defaultTime(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }
}
