import SwiftUI
import CoreImage
import UIKit

/// Settings, built strictly to the final design (no Subscription /
/// Payment method rows -- those were in an earlier draft and were
/// deliberately cut). Several values here read straight off
/// `AppState.registrationDraft` (services count, workplace address,
/// work hours, profile name/photo) instead of the prototype's
/// hardcoded example values, since that data now genuinely exists from
/// Registration.
struct MoreView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showQRSheet = false
    @State private var justCopied = false

    private var draft: RegistrationDraft { appState.registrationDraft }

    private var displayName: String {
        let full = "\(draft.firstName) \(draft.lastName)".trimmingCharacters(in: .whitespaces)
        return full.isEmpty ? Strings.More.profileNamePlaceholder : full
    }

    private var initials: String {
        let combined = [draft.firstName.first, draft.lastName.first].compactMap { $0 }.map(String.init).joined()
        return combined.isEmpty ? "?" : combined.uppercased()
    }

    private var roleLocation: String {
        let role = draft.specialization ?? Strings.More.profileRole
        return draft.city.isEmpty ? role : "\(role) · \(draft.city)"
    }

    private var bookingSlug: String {
        let base = draft.firstName.isEmpty ? "you" : draft.firstName.lowercased()
        return "zapis.kz/\(base)"
    }

    private var workplaceValue: String {
        draft.address.isEmpty ? Strings.More.notSet : draft.address
    }

    private var workScheduleValue: String {
        "\(Self.timeFormatter.string(from: draft.workStart)) – \(Self.timeFormatter.string(from: draft.workEnd))"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.More.title)
                    .font(AppFont.listTitle)
                    .foregroundColor(AppColor.ink)

                profileCard
                    .padding(.top, 14)

                linkCard
                    .padding(.top, 12)

                settingsGroup1
                    .padding(.top, 16)

                settingsGroup2
                    .padding(.top, 12)

                settingsGroup3
                    .padding(.top, 12)

                logOutButton
                    .padding(.top, 20)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .sheet(isPresented: $showQRSheet) {
            qrSheet
        }
    }

    // MARK: - Profile

    private var profileCard: some View {
        Card(radius: Radius.cardLarge) {
            HStack(spacing: 14) {
                avatarView
                VStack(alignment: .leading, spacing: 3) {
                    Text(displayName)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppColor.ink)
                    Text(roleLocation)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Color(hex: 0xC3CBC7))
            }
        }
    }

    private var avatarView: some View {
        Group {
            if let image = draft.avatarImage {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                ZStack {
                    AppColor.brand
                    Text(initials)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(.white)
                }
            }
        }
        .frame(width: 50, height: 50)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - Booking link

    private var linkCard: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Strings.More.linkLabel.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.brand)
                    Text(bookingSlug)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppColor.ink)
                }

                HStack(spacing: 8) {
                    Button {
                        copyLink()
                    } label: {
                        linkActionLabel(title: justCopied ? Strings.More.copied : Strings.More.copy)
                    }
                    Button {
                        showQRSheet = true
                    } label: {
                        linkActionLabel(title: Strings.More.showQR)
                    }
                    ShareLink(item: "https://\(bookingSlug)") {
                        linkActionLabel(title: Strings.More.share)
                    }
                }
            }
        }
    }

    private func linkActionLabel(title: String) -> some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundColor(AppColor.brandTintText)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white)
            .clipShape(Capsule())
    }

    private func copyLink() {
        UIPasteboard.general.string = "https://\(bookingSlug)"
        justCopied = true
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await MainActor.run {
                justCopied = false
            }
        }
    }

    // MARK: - Settings groups

    private var settingsGroup1: some View {
        Card {
            VStack(spacing: 0) {
                settingsRow(title: Strings.More.myServices, value: "\(draft.services.count)")
                CardRowDivider()
                settingsRow(title: Strings.More.workplace, value: workplaceValue)
                CardRowDivider()
                settingsRow(title: Strings.More.workSchedule, value: workScheduleValue)
                CardRowDivider()
                settingsRow(title: Strings.More.notifications, value: nil)
                CardRowDivider()
                settingsRow(title: Strings.More.bookingPage, value: nil)
            }
        }
    }

    private var settingsGroup2: some View {
        Card {
            settingsRow(title: Strings.More.language, value: Strings.More.languageValue)
        }
    }

    private var settingsGroup3: some View {
        Card {
            VStack(spacing: 0) {
                settingsRow(title: Strings.More.helpAndSupport, value: nil)
                CardRowDivider()
                settingsRow(title: Strings.More.about, value: Strings.More.appVersion)
            }
        }
    }

    private func settingsRow(title: String, value: String?) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(AppColor.ink)
            Spacer()
            if let value {
                Text(value)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(AppColor.textSecondary)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(Color(hex: 0xC3CBC7))
        }
        .padding(.vertical, 13)
    }

    // MARK: - Log out

    private var logOutButton: some View {
        Button(Strings.More.logOut) {
            appState.logOut()
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundColor(AppColor.destructive)
        .frame(maxWidth: .infinity)
    }

    // MARK: - QR sheet

    private var qrSheet: some View {
        BottomSheetContainer(title: Strings.More.qrSheetTitle) {
            VStack(spacing: Spacing.base) {
                if let qrImage = generateQRCode(from: "https://\(bookingSlug)") {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 220, height: 220)
                        .padding(Spacing.base)
                        .background(Color.white)
                        .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous))
                }
                Text(bookingSlug)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
            }
            .frame(maxWidth: .infinity)
        }
        .presentationDetents([.medium])
        .appSheetStyle()
    }

    private func generateQRCode(from string: String) -> UIImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(string.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let context = CIContext()
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

#Preview {
    MoreView().environmentObject(AppState())
}
