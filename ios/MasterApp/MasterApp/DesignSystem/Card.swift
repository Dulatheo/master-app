import SwiftUI

/// White rounded container used everywhere in the prototype for grouped
/// content (form sections, list rows, stat tiles).
struct Card<Content: View>: View {
    var radius: CGFloat = Radius.card
    var padding: CGFloat = Spacing.base
    var background: Color = AppColor.cardBackground
    private let content: () -> Content

    init(
        radius: CGFloat = Radius.card,
        padding: CGFloat = Spacing.base,
        background: Color = AppColor.cardBackground,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.radius = radius
        self.padding = padding
        self.background = background
        self.content = content
    }

    var body: some View {
        content()
            .padding(padding)
            .background(background)
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

/// Thin divider matching the `border-bottom:1px solid #eef6f3` rows
/// stacked inside a `Card` (form fields, settings rows).
struct CardRowDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppColor.divider)
            .frame(height: 1)
    }
}
