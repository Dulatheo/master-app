import SwiftUI

/// Placeholder body for a tab whose real screen hasn't landed yet (its
/// stage is still ahead). Swapped out for the real screen as each stage
/// replaces the corresponding branch in `MainTabShell`.
struct ComingSoonView: View {
    let title: String

    var body: some View {
        VStack(spacing: Spacing.sm) {
            Text(title)
                .font(AppFont.screenTitle)
                .foregroundColor(AppColor.ink)
            Text(Strings.ComingSoon.subtitle)
                .font(AppFont.body)
                .foregroundColor(AppColor.textSecondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppColor.screenBackground)
    }
}

#Preview {
    ComingSoonView(title: "Schedule")
}
