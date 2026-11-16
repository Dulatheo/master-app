import SwiftUI

/// Opens the App Store page directly: an `apps.apple.com` link launches the App Store app, and the gate stays
/// in place behind it until the new version is installed.
struct AppUpdateView: View {
    @ObservedObject var model: AppUpdateModel
    let offer: AppUpdateOffer
    @Environment(\.openURL) private var openURL
    @ObservedObject private var localization = LocalizationManager.shared
    @State private var openFailed = false
    var body: some View {
        let copy = offer.texts[localization.currentLanguage == .system ? (Bundle.main.preferredLocalizations.first ?? "en") : localization.currentLanguage.rawValue] ?? offer.texts["en"]
        let optional = offer.mode == "optional"
        ScrollView {
            VStack(spacing: Spacing.lg) {
                Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundColor(AppColor.brand)
                Text(copy?.title ?? (optional ? Strings.AppUpdate.optionalTitle : Strings.AppUpdate.requiredTitle))
                    .font(AppFont.screenTitle).multilineTextAlignment(.center)
                Text(copy?.message ?? (optional ? Strings.AppUpdate.optionalMessage : Strings.AppUpdate.requiredMessage))
                    .font(AppFont.body).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
                PrimaryButton(title: copy?.update ?? Strings.AppUpdate.update) {
                    openURL(offer.storeUrl) { accepted in openFailed = !accepted }
                }
                if optional {
                    SecondaryButton(title: copy?.skip ?? Strings.AppUpdate.skip) { model.skip() }
                }
                if openFailed {
                    Text(Strings.AppUpdate.storeOpenFailed).font(AppFont.body).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
                }
            }.padding(Spacing.lg).padding(.top, Spacing.xl)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
    }
}
