import SwiftUI

/// "Premium" with a lock, next to a feature the master's plan does not include.
struct PremiumBadge: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "lock.fill").font(.system(size: 9, weight: .bold))
            Text(Strings.Subscription.premiumBadge).font(.system(size: 11, weight: .bold))
        }
        .foregroundColor(AppColor.brandDark)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(AppColor.brandTint))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

extension View {
    /// The paywall over this screen, opened by a locked feature. Each screen presents its own: one from the root
    /// cannot open over a sheet.
    func premiumPaywall(isPresented: Binding<Bool>, store: SubscriptionStore) -> some View {
        fullScreenCover(isPresented: isPresented) { PaywallView(store: store) }
    }
}
