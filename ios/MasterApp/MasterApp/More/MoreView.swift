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
    @State private var destination: SettingsDestination?
    @State private var confirmLogOut = false
    @State private var saveFailed = false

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

    private var bookingSlug: String { appState.bookingURL?.absoluteString ?? "" }

    private var workplaceValue: String {
        draft.address.isEmpty ? Strings.More.notSet : draft.address
    }

    private var workScheduleValue: String {
        "\(Self.timeFormatter.string(from: draft.workStart)) – \(Self.timeFormatter.string(from: draft.workEnd))"
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    var body: some View {
        NavigationStack {
            settingsContent
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(Strings.More.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .sheet(item: $destination) { destination in
            SettingsDetailSheet(destination: destination, state: appState)
        }
        .confirmationDialog(Strings.More.logOutConfirmTitle, isPresented: $confirmLogOut, titleVisibility: .visible) {
            Button(Strings.More.logOut, role: .destructive) {
                Task { saveFailed = !(await appState.signOut()) }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: {
            Text(Strings.More.logOutConfirmMessage)
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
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
        Button { destination = .profile } label: {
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
                    .foregroundColor(AppColor.chevron)
            }
        }
        }
        .buttonStyle(.plain)
    }

    private var avatarView: some View {
        Group {
            if let photo = draft.photos.avatar {
                ProfilePhotoView(photo: photo)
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
                BookingPageControl(state: appState)
                if appState.bookingPage?.enabled == true, let url = appState.bookingURL {
                    Text(url.absoluteString)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AppColor.ink)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Button(justCopied ? Strings.More.copied : Strings.More.copy, action: copyLink)
                        Button(Strings.More.showQR) { showQRSheet = true }
                        ShareLink(item: url) { Text(Strings.More.share) }
                    }
                    .buttonStyle(AppButtonStyle(variant: .secondary))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copyLink() {
        UIPasteboard.general.string = bookingSlug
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
                settingsRow(.services, value: "\(draft.services.count)")
                CardRowDivider()
                settingsRow(.workplace, value: workplaceValue)
                CardRowDivider()
                settingsRow(.hours, value: workScheduleValue)
                CardRowDivider()
                settingsRow(.notifications)
                CardRowDivider()
                settingsRow(.bookingPage)
            }
        }
    }

    private var settingsGroup2: some View {
        Card {
            settingsRow(.language, value: Strings.More.languageValue)
        }
    }

    private var settingsGroup3: some View {
        Card {
            VStack(spacing: 0) {
                settingsRow(.support)
                CardRowDivider()
                settingsRow(.about, value: Strings.More.appVersion)
            }
        }
    }

    private func settingsRow(_ target: SettingsDestination, value: String? = nil) -> some View {
        Button { destination = target } label: {
        HStack {
            Text(target.title)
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
                .foregroundColor(AppColor.chevron)
        }
        .padding(.vertical, 13)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Log out

    private var logOutButton: some View {
        Button(Strings.More.logOut) {
            confirmLogOut = true
        }
        .buttonStyle(AppButtonStyle(variant: .destructive))
    }

    // MARK: - QR sheet

    private var qrSheet: some View {
        BottomSheetContainer(title: Strings.More.qrSheetTitle) {
            VStack(spacing: Spacing.base) {
                if let qrImage = generateQRCode(from: bookingSlug) {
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
        .appSheetStyle(height: AppSheetHeight.qrCode)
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

private enum SettingsDestination: String, Identifiable {
    case profile, services, workplace, hours, notifications, bookingPage, language, support, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .profile: return Strings.More.profile
        case .services: return Strings.More.myServices
        case .workplace: return Strings.More.workplace
        case .hours: return Strings.More.workSchedule
        case .notifications: return Strings.More.notifications
        case .bookingPage: return Strings.More.bookingPage
        case .language: return Strings.More.language
        case .support: return Strings.More.helpAndSupport
        case .about: return Strings.More.about
        }
    }
    var isEditable: Bool {
        switch self {
        case .profile, .services, .workplace, .hours, .notifications: return true
        default: return false
        }
    }
}

/// Registration fields are reused against an isolated in-memory draft.
/// Cancel discards edits; Save commits once without replaying registration.
private struct SettingsDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var source: AppState
    @StateObject private var editor: AppState
    @ObservedObject private var localization = LocalizationManager.shared
    @State private var profileSection = 0
    @State private var saveFailed = false
    let destination: SettingsDestination

    init(destination: SettingsDestination, state: AppState) {
        self.destination = destination
        _source = ObservedObject(wrappedValue: state)
        let draftState = AppState(backend: state.backend)
        draftState.registrationDraft = state.registrationDraft
        draftState.notifyBookingRequests = state.notifyBookingRequests
        draftState.notifyCancellations = state.notifyCancellations
        _editor = StateObject(wrappedValue: draftState)
    }

    private var hoursValid: Bool {
        let draft = editor.registrationDraft
        let start = BookingCalendar.minuteOfDay(draft.workStart)
        let end = BookingCalendar.minuteOfDay(draft.workEnd)
        let breakStart = BookingCalendar.minuteOfDay(draft.breakStart)
        let breakEnd = BookingCalendar.minuteOfDay(draft.breakEnd)
        return !draft.selectedWeekdays.isEmpty && end > start
            && breakStart >= start && breakEnd <= end && breakEnd > breakStart
    }

    var body: some View {
        NavigationStack {
            content
                .environmentObject(editor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(destination.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(destination.isEditable ? Strings.Registration.cancel : Strings.Registration.done) {
                            dismiss()
                        }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if destination.isEditable {
                        VStack(spacing: 8) {
                            if destination == .hours && !hoursValid {
                                Text(Strings.More.hoursValidationHint)
                                    .font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            PrimaryButton(title: Strings.More.saveChanges, style: destination == .hours && !hoursValid ? .disabled : .brand) {
                                Task {
                                    if destination == .notifications {
                                        source.notifyBookingRequests = editor.notifyBookingRequests
                                        source.notifyCancellations = editor.notifyCancellations
                                        dismiss()
                                    } else if await source.saveProfile(editor.registrationDraft) {
                                        dismiss()
                                    } else { saveFailed = true }
                                }
                            }
                        }
                        .padding(Spacing.lg)
                        .background(.bar)
                    }
                }
        }
        .preferredColorScheme(.light)
        .tint(AppColor.brand)
        .interactiveDismissDisabled(destination.isEditable)
        .disabled(source.isBusy)
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(source.lastError ?? L("backend.requestFailed")) }
    }

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .profile:
            VStack(spacing: 0) {
                Picker(Strings.More.profileSectionLabel, selection: $profileSection) {
                    Text(Strings.Registration.aboutYouTitle).tag(0)
                    Text(Strings.Registration.myWorkTitle).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(Spacing.lg)
                if profileSection == 0 { AboutYouStepView() } else { MyWorkStepView() }
            }
        case .services: MyServicesStepView()
        case .workplace: WorkplaceStepView()
        case .hours: WorkingHoursStepView()
        case .notifications:
            ScrollView {
                Card {
                    VStack(alignment: .leading, spacing: 18) {
                        Toggle(Strings.More.notifyBookingRequestsToggle, isOn: $editor.notifyBookingRequests)
                        Toggle(Strings.Notifications.filterCancellations, isOn: $editor.notifyCancellations)
                        Text(Strings.More.notificationsPreviewNote)
                            .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    }
                }.padding(Spacing.lg)
            }
        case .bookingPage:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    BookingPageControl(state: source)
                    if source.bookingPage?.enabled == true, let url = source.bookingURL {
                        Text(url.absoluteString).textSelection(.enabled)
                        ShareLink(item: url) { Text(Strings.More.share) }
                    }
                    ForEach(source.bookingServices) { service in
                        Card {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(service.name).font(AppFont.rowTitle)
                                Text("\(service.duration) · \(service.price)")
                                    .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }.padding(Spacing.lg)
            }
        case .language:
            languagePicker
        case .support:
            information(title: Strings.More.supportInfoTitle, message: Strings.More.supportInfoMessage)
        case .about:
            information(title: Strings.More.aboutTitle(version: Strings.More.appVersion), message: Strings.More.aboutInfoMessage)
        }
    }

    /// Tapping a row applies it immediately (`LocalizationManager` pushes
    /// it through `Bundle.setLanguage` and `RootView`'s `.id()` rebuild --
    /// see both) and closes the sheet, matching every other picker sheet
    /// in this app (pick a value, it's applied, the sheet goes away).
    private var languagePicker: some View {
        List {
            Section {
                ForEach(AppLanguage.allCases) { language in
                    Button {
                        localization.currentLanguage = language
                        dismiss()
                    } label: {
                        HStack {
                            Text(language.displayName)
                                .foregroundColor(AppColor.ink)
                            Spacer()
                            if localization.currentLanguage == language {
                                Image(systemName: "checkmark")
                                    .foregroundColor(AppColor.brand)
                            }
                        }
                    }
                    .listRowBackground(AppColor.cardBackground)
                }
            } footer: {
                Text(Strings.More.languageHint)
            }
        }
        .scrollContentBackground(.hidden)
        .background(AppColor.screenBackground)
    }

    private func information(title: String, message: String) -> some View {
        ScrollView {
            Card {
                VStack(alignment: .leading, spacing: 14) {
                    Text(title).font(AppFont.cardTitle)
                    Text(message).font(AppFont.body).foregroundColor(AppColor.textSecondary)
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.padding(Spacing.lg)
        }
        .foregroundColor(AppColor.ink)
    }
}

#Preview {
    MoreView().environmentObject(AppState())
}

/// Publication is explicit: a saved private profile does not publish a page.
private struct BookingPageControl: View {
    @ObservedObject var state: AppState
    @State private var saveFailed = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(L("bookingPage.enabled"), isOn: Binding(
                get: { state.bookingPage?.enabled == true },
                set: { enabled in Task { saveFailed = !(await state.setBookingPageEnabled(enabled)) } }
            ))
            .disabled(state.isBusy || !state.usesBackend)
            Toggle(L("bookingPage.autoConfirm"), isOn: Binding(
                get: { state.bookingPage?.autoConfirm ?? false },
                set: { enabled in Task { saveFailed = !(await state.setAutoConfirmBookings(enabled)) } }
            ))
            .disabled(state.isBusy || !state.usesBackend)
            Text(L("bookingPage.approvalHint"))
                .font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
            Text(L("bookingPage.publicInfo"))
                .font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
            if let url = state.bookingURL, ["localhost", "127.0.0.1", "::1"].contains(url.host ?? "") {
                Text(L("bookingPage.localOnly"))
                    .font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
            }
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(state.lastError ?? L("backend.requestFailed")) }
    }
}
