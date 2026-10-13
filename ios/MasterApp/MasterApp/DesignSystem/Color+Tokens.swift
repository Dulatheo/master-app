import SwiftUI

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Palette lifted from the Claude Design prototype (`Beauty Master Prototype.dc.html`).
enum AppColor {
    static let brand = Color(hex: 0x0F9E72)
    static let brandDark = Color(hex: 0x0B7A58)
    static let brandTint = Color(hex: 0xE3F3EC)
    static let brandTintText = Color(hex: 0x0B7A58)

    static let ink = Color(hex: 0x14181C)
    static let inkHover = Color(hex: 0x2A3238)

    static let textSecondary = Color(hex: 0x7B848D)
    static let textMuted = Color(hex: 0x9AA2AA)

    static let screenBackground = Color(hex: 0xF2F6F4)
    static let cardBackground = Color.white
    static let divider = Color(hex: 0xEEF6F3)

    static let disabledBackground = Color(hex: 0xDBE9E4)
    static let disabledText = Color(hex: 0x9AA2AA)

    static let destructive = Color(hex: 0xC0603A)

    static let placeholderStripeLight = Color(hex: 0xE6ECEA)
    static let placeholderStripeLighter = Color(hex: 0xF4F7F6)

    static let selectionRing = brand

    /// Trailing disclosure-row chevrons throughout the app.
    static let chevron = Color(hex: 0xC3CBC7)
    /// Inactive progress dots / drag handles.
    static let dotInactive = Color(hex: 0xD6DEE2)
    /// Dashed borders on empty states and "add" tiles.
    static let dashedBorder = Color(hex: 0xCBD8D3)
}

extension ServicePalette {
    static func display(_ hex: String) -> Color {
        Color(hex: UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0x0F766E)
    }
}
