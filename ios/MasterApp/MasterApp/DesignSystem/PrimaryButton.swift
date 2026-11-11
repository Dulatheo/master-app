import SwiftUI

/// Full-width pill button. Matches the prototype's primary CTA
/// (`background:#0f9e72` on most screens, `background:#14181c` on the
/// final "Готово"/Done step, and a disabled grey state when a required
/// field hasn't been filled in yet).
struct PrimaryButton: View {
    enum Style: Equatable {
        case brand
        case dark
        case destructive
        case disabled
    }

    let title: String
    var style: Style = .brand
    let action: () -> Void

    private var variant: AppButtonStyle.Variant {
        switch style {
        case .dark: return .dark
        case .destructive: return .destructiveFilled
        case .brand, .disabled: return .brand
        }
    }

    var body: some View {
        Button(title, action: action)
            .buttonStyle(AppButtonStyle(variant: variant))
            .disabled(style == .disabled)
    }
}
