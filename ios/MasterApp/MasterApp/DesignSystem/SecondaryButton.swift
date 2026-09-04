import SwiftUI

/// Muted white pill button used alongside a `PrimaryButton`
/// (e.g. "Decline" next to "Confirm" on a booking request card).
struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(AppColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
        }
        .background(Color.white)
        .clipShape(Capsule())
    }
}
