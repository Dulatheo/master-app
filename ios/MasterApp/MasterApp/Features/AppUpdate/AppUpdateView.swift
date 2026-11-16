import SwiftUI
import StoreKit

struct AppUpdateView: View {
    @ObservedObject var model: AppUpdateModel
    let offer: AppUpdateOffer
    @Environment(\.openURL) private var openURL
    @ObservedObject private var localization = LocalizationManager.shared
    @State private var store = false
    var body: some View {
        let copy = offer.texts[localization.currentLanguage == .system ? (Bundle.main.preferredLocalizations.first ?? "en") : localization.currentLanguage.rawValue] ?? offer.texts["en"]
        ScrollView {
            VStack(spacing: Spacing.lg) {
                Image(systemName: "arrow.down.circle").font(.largeTitle).foregroundColor(AppColor.brand)
                Text(copy?.title ?? Strings.AppUpdate.title).font(AppFont.screenTitle).multilineTextAlignment(.center)
                Text(copy?.message ?? Strings.AppUpdate.message).font(AppFont.body).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
                PrimaryButton(title: copy?.update ?? Strings.AppUpdate.update) { store = true }
                if offer.mode == "optional" {
                    SecondaryButton(title: copy?.skip ?? Strings.AppUpdate.skip) { model.skip() }
                }
                Button(Strings.AppUpdate.openStore) { openURL(offer.storeUrl) }.buttonStyle(AppButtonStyle(variant: .secondary))
            }.padding(Spacing.lg).padding(.top, Spacing.xl)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(isPresented: $store) {
            AppStoreProduct(url: offer.storeUrl) { store = false; openURL(offer.storeUrl) }
        }
    }
}
private struct AppStoreProduct: UIViewControllerRepresentable {
    let url: URL
    let failed: () -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator { dismiss() } }
    func makeUIViewController(context: Context) -> SKStoreProductViewController {
        let controller = SKStoreProductViewController()
        controller.delegate = context.coordinator
        let id = url.lastPathComponent.replacingOccurrences(of: "id", with: "")
        controller.loadProduct(withParameters: [SKStoreProductParameterITunesItemIdentifier: id]) { loaded, _ in
            if !loaded { failed() }
        }
        return controller
    }
    func updateUIViewController(_ controller: SKStoreProductViewController, context: Context) {}
    final class Coordinator: NSObject, SKStoreProductViewControllerDelegate {
        let close: () -> Void
        init(close: @escaping () -> Void) { self.close = close }
        func productViewControllerDidFinish(_ viewController: SKStoreProductViewController) { close() }
    }
}
