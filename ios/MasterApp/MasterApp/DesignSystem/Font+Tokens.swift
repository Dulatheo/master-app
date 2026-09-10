import SwiftUI

/// Type scale lifted from the Claude Design prototype. Sizes/weights match the
/// `font:` shorthand values found on each screen (e.g. `700 26px` -> `.bold, 26`).
enum AppFont {
    static let screenTitle = Font.system(size: 26, weight: .bold)
    static let listTitle = Font.system(size: 25, weight: .bold)
    static let sheetTitle = Font.system(size: 18, weight: .bold)

    static let cardTitle = Font.system(size: 15, weight: .semibold)
    static let rowTitle = Font.system(size: 14.5, weight: .semibold)

    static let body = Font.system(size: 13.5, weight: .regular)
    static let bodySmall = Font.system(size: 12.5, weight: .regular)

    static let eyebrow = Font.system(size: 10.5, weight: .semibold)
    static let button = Font.system(size: 14.5, weight: .bold)
    static let statValue = Font.system(size: 32, weight: .bold)
}

/// Small-caps section label used throughout the prototype
/// ("СПЕЦИАЛИЗАЦИЯ", "СТАЖ РАБОТЫ", ...) — uppercase + wide tracking.
struct EyebrowText: View {
    let text: String
    var color: Color = AppColor.textMuted

    var body: some View {
        Text(text.uppercased())
            .font(AppFont.eyebrow)
            .tracking(1.1)
            .foregroundColor(color)
    }
}
