import Foundation

enum TimelineFormat {
    static let durations = [15, 30, 45, 60, 90, 120, 180]

    static func time(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// "45 мин", "1 ч", "1 ч 30 мин".
    static func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return Strings.Common.minutesShort(minutes) }
        let hours = String(format: L("common.durationHours"), minutes / 60)
        return minutes % 60 == 0 ? hours : "\(hours) \(Strings.Common.minutesShort(minutes % 60))"
    }

    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "чт, 16 октября".
    static func sheetDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EE, d MMMM"
        return formatter.string(from: date).replacingOccurrences(of: ".", with: "").lowercasedUnlessEnglish(locale)
    }

    /// "чт 16 окт".
    static func shortDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EE d MMM"
        return formatter.string(from: date).replacingOccurrences(of: ".", with: "").lowercasedUnlessEnglish(locale)
    }
}

private extension String {
    /// "вс, 18 октября" in Russian / Kazakh; English keeps "Sun, 18 October".
    func lowercasedUnlessEnglish(_ locale: Locale) -> String {
        locale.identifier.hasPrefix("en") ? self : lowercased(with: locale)
    }
}
