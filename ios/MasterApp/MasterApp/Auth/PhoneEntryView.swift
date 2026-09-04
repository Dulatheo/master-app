import SwiftUI

/// Step 1 of Authorization: phone number entry.
struct PhoneEntryView: View {
    @EnvironmentObject private var appState: AppState
    @State private var phone: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            badge

            Text(Strings.Auth.phoneTitle)
                .font(AppFont.screenTitle)
                .foregroundColor(AppColor.ink)
                .padding(.top, 22)

            Text(Strings.Auth.phoneSubtitle)
                .font(AppFont.body)
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, 10)

            phoneField
                .padding(.top, 22)

            featureList
                .padding(.top, 22)

            Spacer(minLength: Spacing.base)

            Text(Strings.Auth.termsNotice)
                .font(.system(size: 11.5))
                .foregroundColor(AppColor.textMuted)
                .padding(.bottom, Spacing.md)

            PrimaryButton(title: Strings.Auth.getCode, style: .brand) {
                appState.go(to: .verificationCode)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.bottom, Spacing.lg)
        .background(AppColor.screenBackground.ignoresSafeArea())
    }

    private var badge: some View {
        Text(Strings.Auth.appBadge.uppercased())
            .font(.system(size: 10, weight: .bold))
            .tracking(1.5)
            .foregroundColor(AppColor.brand)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(AppColor.brandTint)
            .clipShape(Capsule())
    }

    private var phoneField: some View {
        HStack(spacing: 8) {
            Text(Strings.Auth.phoneCountryCode)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(AppColor.ink)
                .padding(.horizontal, 14)
                .padding(.vertical, 16)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))

            TextField(Strings.Auth.phonePlaceholder, text: $phone)
                .keyboardType(.numberPad)
                .font(.system(size: 16, weight: .bold))
                .tracking(0.5)
                .padding(.horizontal, 16)
                .padding(.vertical, 16)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var featureList: some View {
        VStack(alignment: .leading, spacing: 14) {
            FeatureBullet(title: Strings.Auth.feature1Title, subtitle: Strings.Auth.feature1Subtitle)
            FeatureBullet(title: Strings.Auth.feature2Title, subtitle: Strings.Auth.feature2Subtitle)
            FeatureBullet(title: Strings.Auth.feature3Title, subtitle: Strings.Auth.feature3Subtitle)
        }
    }
}

private struct FeatureBullet: View {
    let title: String
    let subtitle: String

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "checkmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColor.brand)
                .frame(width: 20, height: 20)
                .background(AppColor.brandTint)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                Text(subtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(AppColor.textSecondary)
            }
        }
    }
}

#Preview {
    PhoneEntryView().environmentObject(AppState())
}
