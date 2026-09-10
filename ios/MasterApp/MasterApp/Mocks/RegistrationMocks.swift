import Foundation

/// One row in "My services" / added via "Add service" — in-memory only,
/// built up over the course of Registration.
struct MockService: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var duration: String
    var price: String
}

/// Static option lists for the Registration flow, matching the
/// prototype's `expOptions` / `specOptions` / `durOptions` / `BY_SPEC`
/// data.
enum RegistrationMocks {
    static let experienceOptions = ["Under 1 year", "1–3 years", "3–5 years", "5+ years"]

    static let durationOptions = ["30 min", "45 min", "1 h", "1 h 30 min", "2 h", "3 h"]

    static let specializations = [
        "Beauty salon specialist",
        "Doctor",
        "Psychiatrist",
        "Massage therapist",
        "Photographer",
        "Business consultant",
        "Trainer",
    ]

    /// Suggested services per specialization, offered in the service
    /// picker sheet when adding a new service.
    static let servicesBySpecialization: [String: [String]] = [
        "Beauty salon specialist": ["Haircut", "Hair coloring", "Styling", "Manicure", "Pedicure", "Brows & lashes"],
        "Doctor": ["Initial visit", "Follow-up visit", "Online consultation", "Check-up"],
        "Psychiatrist": ["Initial consultation", "Follow-up session", "Online session", "Assessment"],
        "Massage therapist": ["Relaxing massage", "Deep tissue massage", "Sports massage", "Back & neck massage"],
        "Photographer": ["Portrait session", "Family photoshoot", "Event coverage", "Photo retouching"],
        "Business consultant": ["Strategy session", "Business audit", "Online consultation", "Follow-up session"],
        "Trainer": ["Personal training", "Group class", "Online coaching", "Fitness assessment"],
    ]

    static let weekdaySymbols = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
}
