import SwiftUI
import CoreImage
import UIKit

/// "Share link" + "QR code" pair for empty states. Without a published
/// booking page both open More → Appointment settings, where online booking is switched on.
struct BookingShareButtons: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var bookingSettings: BookingSettingsStore
    var qrTitle: String = Strings.Home.showQRCode
    @State private var showQR = false

    private var link: URL? { bookingSettings.bookingPage?.enabled == true ? bookingSettings.bookingURL : nil }

    var body: some View {
        HStack(spacing: 8) {
            if let link {
                ShareLink(item: link) { Text(Strings.Home.shareLink) }
                    .buttonStyle(AppButtonStyle(variant: .brand))
                SecondaryButton(title: qrTitle) { showQR = true }
            } else {
                PrimaryButton(title: Strings.Home.shareLink, style: .brand) { openBookingSettings() }
                SecondaryButton(title: qrTitle) { openBookingSettings() }
            }
        }
        .sheet(isPresented: $showQR) {
            BookingQRCodeSheet(link: link?.absoluteString ?? "")
        }
    }

    private func openBookingSettings() {
        router.openBookingSettings = true
        router.go(to: .more)
    }
}

struct BookingQRCodeSheet: View {
    let link: String

    var body: some View {
        BottomSheetContainer(title: Strings.More.qrSheetTitle) {
            VStack(spacing: Spacing.base) {
                if let qrImage = Self.qrCode(from: link) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(Spacing.base)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                Text(link)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
            }
            .frame(maxWidth: .infinity)
        }
        .appSheetStyle(height: AppSheetHeight.qrCode)
    }

    static func qrCode(from string: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
