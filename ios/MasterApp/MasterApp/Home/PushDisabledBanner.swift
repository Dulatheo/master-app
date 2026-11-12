import SwiftUI

/// The "push notifications are off" card (design "PushDisabledBanner"): shown while the system
/// permission is off; the button opens the app's notification settings. On Home ✕ hides it for a
/// month; More → Notifications shows it without ✕, for as long as the permission is off.
/// The app is light-only, so only the light variant of the design is used.
struct PushDisabledBanner: View {
    /// Passed in: the settings sheet's environment holds an edited copy of the dependencies.
    @ObservedObject var push: PushCenter
    var dismissible = true

    private static let background = Color(red: 1, green: 0xF1 / 255, blue: 0xE6 / 255)
    private static let title = Color(red: 0x14 / 255, green: 0x18 / 255, blue: 0x1C / 255)
    private static let text = Color(red: 0x7A / 255, green: 0x4A / 255, blue: 0x2A / 255)
    private static let accent = Color(red: 0xB4 / 255, green: 0x53 / 255, blue: 0x1A / 255)

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bell.slash")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(Self.accent)
                    .frame(width: 36, height: 36)
                    .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(Strings.Push.bannerTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(Self.title)
                    Text(Strings.Push.bannerText)
                        .font(.system(size: 13))
                        .lineSpacing(2.5) // Line height 1.4.
                        .foregroundColor(Self.text)
                }
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.trailing, dismissible ? 24 : 0)
            }
            Button(action: push.openSystemSettings) {
                Text(Strings.Push.openSettings)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(maxWidth: .infinity, minHeight: 41)
                    .background(AppColor.brand, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .background(Self.background, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(alignment: .topTrailing) {
            if dismissible { closeButton }
        }
        .accessibilityElement(children: .contain)
    }

    private var closeButton: some View {
        Button { withAnimation(.easeInOut(duration: 0.2)) { push.dismissBanner() } } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(Self.accent)
                .frame(width: 28, height: 28)
                .background(Self.accent.opacity(0.1), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Strings.Push.close)
        .padding(10)
    }
}

#Preview {
    PushDisabledBanner(push: AppDependencies().push).padding(16)
}
