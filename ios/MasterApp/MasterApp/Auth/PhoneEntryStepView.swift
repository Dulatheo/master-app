import SwiftUI

/// Authorization step 1 content: phone number entry. Get Code pushes the
/// verification screen onto Auth's `NavigationStack` via
/// `AppRouter.advanceAuthStep()`.
struct PhoneEntryStepView: View {
    @EnvironmentObject private var session: AuthSession
    @State private var phoneText: String = ""
    @State private var showError = false
    /// The Terms of Use or Privacy Policy page opened from the notice above Get Code.
    @State private var legalPage: SiteLink?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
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

                if session.backend?.baseURL?.scheme == "http" {
                    Text(L("backend.testCodeHint")).font(.caption).foregroundColor(AppColor.textSecondary).padding(.top, 12)
                }

                featureList
                    .padding(.top, 22)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            VStack(alignment: .leading, spacing: Spacing.md) {
                Text(AppInfo.legalNotice(Strings.Auth.termsNotice, language: SupportViewModel.appLanguage))
                    .font(.system(size: 11.5))
                    .foregroundColor(AppColor.textMuted)
                    .tint(AppColor.brand)
                    .environment(\.openURL, OpenURLAction { url in legalPage = SiteLink(url: url); return .handled })
                    .accessibilityIdentifier("auth-terms-notice")

                PrimaryButton(title: session.isBusy ? L("backend.wait") : Strings.Auth.getCode,
                              style: Client.phoneDigits(phoneText).count == 10 && !session.isBusy ? .brand : .disabled) {
                    Task { showError = !(await session.requestCode(phone: "+7" + Client.phoneDigits(phoneText))) }
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.base)
            .background(.bar)
        }
        .fullScreenCover(item: $legalPage) { page in SafariView(url: page.url).ignoresSafeArea() }
        .alert(L("backend.errorTitle"), isPresented: $showError) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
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

            TextField(
                "",
                text: $phoneText,
                prompt: Text(Strings.Auth.phonePlaceholder)
                    .foregroundColor(AppColor.textMuted)
            )
            .keyboardType(.numberPad)
            .font(.system(size: 16, weight: .bold))
            .tracking(0.5)
            .foregroundColor(AppColor.ink)
            .padding(.horizontal, 16)
            .padding(.vertical, 16)
            .background(Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .onChange(of: phoneText) { newValue in
                let digits = String(newValue.filter(\.isNumber).prefix(10))
                let formatted = Self.formatKazakhPhone(digits: digits)
                if formatted != phoneText {
                    phoneText = formatted
                }
            }
        }
    }

    /// Formats raw digits as a Kazakhstan number: `(XXX) XXX - XX - XX`.
    private static func formatKazakhPhone(digits: String) -> String {
        let chars = Array(digits)
        guard !chars.isEmpty else { return "" }

        var result = "(" + String(chars.prefix(3))
        if chars.count >= 3 { result += ")" }
        if chars.count > 3 {
            result += " " + String(chars[3..<min(6, chars.count)])
        }
        if chars.count > 6 {
            result += " - " + String(chars[6..<min(8, chars.count)])
        }
        if chars.count > 8 {
            result += " - " + String(chars[8..<min(10, chars.count)])
        }
        return result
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
    PhoneEntryStepView().appEnvironment(AppDependencies())
}
