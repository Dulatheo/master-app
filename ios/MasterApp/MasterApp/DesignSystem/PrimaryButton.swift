import SwiftUI

/// Full-width pill button. Matches the prototype's primary CTA
/// (`background:#0f9e72` on most screens, `background:#14181c` on the
/// final "Готово"/Done step, and a disabled grey state when a required
/// field hasn't been filled in yet).
struct PrimaryButton: View {
    enum Style: Equatable {
        case brand
        case dark
        case disabled
    }

    let title: String
    var style: Style = .brand
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(AppButtonStyle(variant: style == .dark ? .dark : .brand))
            .disabled(style == .disabled)
    }
}
