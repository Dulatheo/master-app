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

        var background: Color {
            switch self {
            case .brand: return AppColor.brand
            case .dark: return AppColor.ink
            case .disabled: return AppColor.disabledBackground
            }
        }

        var foreground: Color {
            switch self {
            case .brand, .dark: return .white
            case .disabled: return AppColor.disabledText
            }
        }
    }

    let title: String
    var style: Style = .brand
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(AppFont.button)
                .foregroundColor(style.foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
        }
        .background(style.background)
        .clipShape(Capsule())
        .disabled(style == .disabled)
    }
}
