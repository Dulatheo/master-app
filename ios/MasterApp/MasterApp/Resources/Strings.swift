import Foundation

/// All user-facing copy lives here, grouped by screen/section, instead of
/// being inlined in views. English is the source language the mockup was
/// translated into; this indirection is what makes future localization a
/// find-and-replace instead of a hunt through SwiftUI views.
enum Strings {
    enum TabBar {
        static let home = "Home"
        static let schedule = "Schedule"
        static let clients = "Clients"
        static let notifications = "Alerts"
        static let more = "More"
    }
}
