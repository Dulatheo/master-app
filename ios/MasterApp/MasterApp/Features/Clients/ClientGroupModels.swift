import Foundation

// Thresholds, counts and plural forms for "Группы клиентов". Kept free of
// SwiftUI so the stores and the command-line tests compile without the views.

struct ClientGroupSettings: Codable, Equatable {
    var newDays: Int
    var regularVisits: Int
    var regularDays: Int
    var lapsedDays: Int

    static let defaults = ClientGroupSettings(newDays: 30, regularVisits: 3, regularDays: 90, lapsedDays: 60)

    /// Wheel values: steps of 1 visit or 7 days; the default and the maximum are always offered.
    static let newOptions = options(7...90, step: 7, extra: [30])
    static let regularVisitOptions = Array(2...12)
    static let regularDayOptions = options(30...365, step: 7, extra: [90])
    static let lapsedOptions = options(14...365, step: 7, extra: [60])

    private static func options(_ range: ClosedRange<Int>, step: Int, extra: [Int]) -> [Int] {
        Array(Set(Array(stride(from: range.lowerBound, through: range.upperBound, by: step)) + [range.upperBound] + extra)).sorted()
    }

    /// Long ago must be longer than new, or a client could be both.
    var isValid: Bool { lapsedDays > newDays }
}

struct ClientGroupCounts: Decodable, Equatable {
    var all: Int
    var new: Int
    var regular: Int
    var lapsed: Int
    var blocked: Int

    func count(_ group: ClientSegment) -> Int {
        switch group {
        case .new: return new
        case .regular: return regular
        case .lapsed: return lapsed
        }
    }
}

struct ClientGroupsPage: Decodable {
    var settings: ClientGroupSettings
    var defaults: ClientGroupSettings
    var counts: ClientGroupCounts
}

/// Russian-style plural forms shared by Kazakh; English uses one / many.
enum Plural {
    static func form(_ value: Int) -> String {
        let language = LocalizationManager.shared.currentLanguage
        let code = language == .system ? Locale.current.languageCode : language.rawValue
        if code == "en" { return value == 1 ? "One" : "Many" }
        if (11...14).contains(value % 100) { return "Many" }
        if value % 10 == 1 { return "One" }
        if (2...4).contains(value % 10) { return "Few" }
        return "Many"
    }
    static func days(_ value: Int) -> String { String(format: L("plural.day" + form(value)), value) }
    static func visits(_ value: Int) -> String { String(format: L("plural.visit" + form(value)), value) }
    static func clients(_ value: Int) -> String { String(format: L("plural.client" + form(value)), value) }
    static func weeks(_ value: Int) -> String { String(format: L("plural.week" + form(value)), value) }
    /// "визит / визита / визитов" without the number, for labels under a figure.
    static func visitWord(_ value: Int) -> String { L("clientCard.visitWord" + form(value)) }
}
