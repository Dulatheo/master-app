// The command-line state tests do not host UIKit windows or haptics.
// Production uses DesignSystem/SuccessBanner.swift, compiled by the iOS target.
// The stub has the production signature and records every call for the tests.
@MainActor
enum SuccessBanner {
    struct Shown {
        let text: String
        let subtitle: String?
        let dark: Bool
        let action: (() -> Void)?
    }

    private(set) static var shown: [Shown] = []

    static func reset() { shown = [] }

    static func show(_ text: String, subtitle: String? = nil, dark: Bool = false, action: (() -> Void)? = nil) {
        shown.append(Shown(text: text, subtitle: subtitle, dark: dark, action: action))
    }
}
