import SwiftUI

/// Muted white pill button used alongside a `PrimaryButton`
/// (e.g. "Decline" next to "Confirm" on a booking request card).
struct SecondaryButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(AppButtonStyle(variant: .secondary))
    }
}
