import Foundation

/// All user-facing copy lives here, grouped by screen/section, instead of
/// being inlined in views. English is the source language the mockup was
/// translated into; this indirection is what makes future localization a
/// find-and-replace instead of a hunt through SwiftUI views.
enum Strings {
    enum Auth {
        static let appBadge = "MasterApp"

        static let phoneTitle = "Your phone\nnumber"
        static let phoneSubtitle = "We'll send a verification code by SMS"
        static let phoneCountryCode = "+7"
        static let phonePlaceholder = "(777) 123 - 45 - 67"

        static let feature1Title = "Schedule and appointments"
        static let feature1Subtitle = "All of the day's visits in one screen"
        static let feature2Title = "Clients book themselves"
        static let feature2Subtitle = "You send a link, the app holds the slots"
        static let feature3Title = "Reminders without you"
        static let feature3Subtitle = "The client gets an SMS before the visit"

        static let termsNotice = "By continuing, you agree to the Terms of Use"
        static let getCode = "Get code"

        static let back = "‹ Back"
        static let codeTitle = "SMS code"
        static func codeSubtitle(phone: String) -> String { "Sent to \(phone)" }
        static func resendIn(seconds: Int) -> String { "Resend in 0:\(String(format: "%02d", seconds))" }
        static let resendNow = "Resend code"
        static let confirm = "Confirm"
    }

    enum TabBar {
        static let home = "Home"
        static let schedule = "Schedule"
        static let clients = "Clients"
        static let notifications = "Alerts"
        static let more = "More"
    }
}
