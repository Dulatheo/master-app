import SwiftUI

/// Shared appearance and interaction for full-width action buttons.
/// Apply directly to a Button or use PrimaryButton / SecondaryButton.
struct AppButtonStyle: ButtonStyle {
    enum Variant {
        case brand
        case dark
        case secondary
        case destructive
        case destructiveFilled
    }

    var variant: Variant = .brand
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(variant == .secondary ? .system(size: 13, weight: .medium) : AppFont.button)
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, variant == .secondary ? 12 : 16)
            .frame(minHeight: 44)
            .background(background)
            .clipShape(Capsule())
            // Include all label padding in hit testing, even inside a
            // container that applies PlainButtonStyle to its other buttons.
            .contentShape(Rectangle())
            .opacity(configuration.isPressed && isEnabled ? 0.8 : 1)
    }

    private var foreground: Color {
        guard isEnabled else { return AppColor.disabledText }
        if variant == .destructive { return AppColor.destructive }
        return variant == .secondary ? AppColor.textSecondary : .white
    }

    private var background: Color {
        guard isEnabled else { return AppColor.disabledBackground }
        switch variant {
        case .brand: return AppColor.brand
        case .destructiveFilled: return .red
        case .dark: return AppColor.ink
        case .secondary, .destructive: return AppColor.cardBackground
        }
    }
}

#Preview {
    VStack(spacing: 16) {
        PrimaryButton(title: "Select date") {}
        PrimaryButton(title: "Create appointment", style: .dark) {}
        SecondaryButton(title: "Cancel") {}
        PrimaryButton(title: "Unavailable") {}.disabled(true)
    }
    .buttonStyle(.plain)
    .padding()
    .background(AppColor.screenBackground)
    .preferredColorScheme(.light)
}
