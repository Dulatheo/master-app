import SwiftUI
import UIKit

/// Settings, built strictly to the final design (no Subscription /
/// Payment method rows -- those were in an earlier draft and were
/// deliberately cut). Several values here read straight off
/// `AppState.registrationDraft` (services count, workplace address,
/// work hours, profile name) instead of the prototype's
/// hardcoded example values, since that data now genuinely exists from
/// Registration.
struct MoreView: View {
    @EnvironmentObject private var appState: AppState
    @State private var showQRSheet = false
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
        let role = L("registrationMocks.specBeautySalon")
        let location = KZLocations.display(city: draft.city, region: "")
        return location.isEmpty ? role : "\(role) · \(location)"
    }

    private var bookingSlug: String { appState.bookingURL?.absoluteString ?? "" }

    private var workplaceValue: String {
        if let places = draft.workplaces { return places.count > 1 ? String(places.count) : places.first?.address ?? Strings.More.notSet }
        return draft.address.isEmpty ? Strings.More.notSet : draft.address
    }

    private var workScheduleValue: String {
        if !draft.dayHours.isEmpty { return L("more.hoursVaries") }
        return "\(Self.timeFormatter.string(from: draft.workStart)) – \(Self.timeFormatter.string(from: draft.workEnd))"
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
                // A pushed screen that hides the tab bar and presented a sheet can leave it hidden on the way back.
                .toolbar(.visible, for: .tabBar)
                .task { await appState.loadBookingPage() }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .sheet(item: $destination) { destination in
            SettingsDetailSheet(destination: destination, state: appState)
        }
        .alert(Strings.More.logOutConfirmTitle, isPresented: $confirmLogOut) {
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
        .onAppear { presentBookingSettingsIfNeeded() }
        .onChange(of: appState.openBookingSettings) { _ in presentBookingSettingsIfNeeded() }
    }

    private func presentBookingSettingsIfNeeded() {
        guard appState.openBookingSettings else { return }
        appState.openBookingSettings = false
        destination = .bookingSettings
    }

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                profileCard
                if appState.bookingPage?.enabled == true, appState.bookingURL != nil {
                    linkCard
                }
                settingsGroup1
                settingsGroup2
                settingsGroup3
                logOutButton
                    .padding(.top, 6)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, Spacing.lg)
        }
        .sheet(isPresented: $showQRSheet) {
            BookingQRCodeSheet(link: bookingSlug)
        }
    }

    /// White rounded group of rows, as in the design (padding 2 × 18).
    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 18)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
    }

    private static let rowDivider = Color(hex: 0xF1F5F3)

    // MARK: - Profile

    private var profileCard: some View {
        Button { destination = .profile } label: {
            HStack(spacing: 13) {
                avatarView
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(AppColor.ink)
                        .lineLimit(1)
                    Text(roleLocation)
                        .font(.system(size: 12.5))
                        .foregroundColor(AppColor.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(AppColor.chevron)
            }
            .padding(.vertical, 15)
            .padding(.horizontal, 17)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var avatarView: some View {
        Group {
            if let photo = draft.photos.avatar {
                ProfilePhotoView(photo: photo)
            } else {
                Text(initials)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(AppColor.brand)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hex: 0xEEF6F3))
            }
        }
        .frame(width: 52, height: 52)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - Booking link

    private var linkCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("more.linkTitle"))
                .font(.system(size: 16, weight: .bold))
                .tracking(-0.16)
                .foregroundColor(AppColor.ink)
            Text(L("more.linkSubtitle"))
                .font(.system(size: 13))
                .lineSpacing(2.5)
                .foregroundColor(Color(hex: 0x3F6B5C))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 7) {
                step(1, L("more.linkStep1"))
                step(2, L("more.linkStep2"))
                step(3, L("more.linkStep3"))
            }
            .padding(.top, 12)
            HStack(spacing: 8) {
                Text(bookingSlug.replacingOccurrences(of: "https://", with: "").replacingOccurrences(of: "http://", with: ""))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.ink)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(action: copyLink) {
                    Text(Strings.More.copy)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.vertical, 9)
                        .padding(.horizontal, 14)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(AppColor.brand))
                }
                .buttonStyle(.plain)
            }
            .padding(.vertical, 6)
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white))
            .padding(.top, 13)
            HStack(spacing: 8) {
                if let url = appState.bookingURL {
                    ShareLink(item: url) { linkPill(Strings.More.share, foreground: .white, background: AppColor.brand) }
                        .buttonStyle(.plain)
                }
                Button { showQRSheet = true } label: { linkPill(Strings.More.showQR, foreground: AppColor.brandTintText, background: .white) }
                    .buttonStyle(.plain)
            }
            .padding(.top, 8)
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.brandTint))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 10) {
            Text("\(number)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColor.brandTintText)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.white))
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(AppColor.ink)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func linkPill(_ title: String, foreground: Color, background: Color) -> some View {
        Text(title)
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(foreground)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(Capsule().fill(background))
            .contentShape(Capsule())
    }

    private func copyLink() {
        UIPasteboard.general.string = bookingSlug
        SuccessBanner.show(L("banner.linkCopied"))
    }

    // MARK: - Settings groups

    /// "24 за октябрь": completed visits in the current calendar month.
    private var historyValue: String? {
        let calendar = BookingCalendar.calendar
        let now = Date()
        let count: Int
        if appState.usesBackend {
            count = appState.monthDone
        } else {
            count = AppointmentHistory.entries(appState.bookings, cancelled: appState.cancelledAppointmentIDs,
                                               noShow: appState.noShowAppointmentIDs, period: .all)
                .filter { $0.isDone && calendar.isDate($0.booking.start, equalTo: now, toGranularity: .month) }.count
        }
        guard count > 0 else { return nil }
        let language = LocalizationManager.shared.currentLanguage
        let locale = language == .system ? Locale.current : Locale(identifier: language.rawValue)
        let month = now.formatted(BookingCalendar.formatStyle.locale(locale).month(.wide)).lowercased(with: locale)
        return String(format: L("more.historyMonth"), count, month)
    }

    private var settingsGroup1: some View {
        group {
            NavigationLink { HistoryView(store: appState.historyStore) } label: { rowLabel(L("history.title"), value: historyValue) }
                .buttonStyle(.plain)
            rowDivider
            settingsRow(.services, value: "\(draft.services.count)")
            rowDivider
            NavigationLink { PromotionsView(store: appState.promotionsStore) } label: {
                rowLabel(L("promotions.title"), value: appState.promotionsStore.activeCount > 0 ? "\(appState.promotionsStore.activeCount)" : nil, discountIcon: true)
            }
            .buttonStyle(.plain)
            .task { await appState.promotionsStore.load() }
            rowDivider
            settingsRow(.workplace, value: workplaceValue)
            rowDivider
            settingsRow(.hours, value: workScheduleValue)
            rowDivider
            settingsRow(.notifications)
            rowDivider
            settingsRow(.bookingSettings)
            rowDivider
            settingsRow(.bookingPage)
            rowDivider
            NavigationLink { ClientGroupsView(store: appState.clientsStore) } label: { rowLabel(L("more.clientGroups"), value: nil) }
                .buttonStyle(.plain)
        }
    }

    private var settingsGroup2: some View {
        group { settingsRow(.language, value: Strings.More.languageValue) }
    }

    private var settingsGroup3: some View {
        group {
            settingsRow(.support)
            rowDivider
            settingsRow(.about, value: Strings.More.appVersion)
        }
    }

    private var rowDivider: some View { Rectangle().fill(Self.rowDivider).frame(height: 1) }

    private func settingsRow(_ target: SettingsDestination, value: String? = nil) -> some View {
        Button { destination = target } label: { rowLabel(target.title, value: value) }
            .buttonStyle(.plain)
    }

    private func rowLabel(_ title: String, value: String?, discountIcon: Bool = false) -> some View {
        HStack(spacing: 9) {
            if discountIcon {
                PriceTagIcon(size: 15, color: DiscountStyle.text)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DiscountStyle.fill))
            }
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(AppColor.ink)
            Spacer(minLength: 8)
            if let value {
                Text(value)
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.textMuted)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(AppColor.chevron)
        }
        .padding(.vertical, 14)
        .contentShape(Rectangle())
    }

    // MARK: - Log out

    private var logOutButton: some View {
        Button { confirmLogOut = true } label: {
            Text(Strings.More.logOut)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(AppColor.destructive)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

}

private enum SettingsDestination: String, Identifiable {
    case profile, services, workplace, hours, notifications, bookingSettings, bookingPage, language, support, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .profile: return Strings.More.profile
        case .services: return Strings.More.myServices
        case .workplace: return L("places.title")
        case .hours: return Strings.More.workSchedule
        case .notifications: return Strings.More.notifications
        case .bookingSettings: return Strings.More.bookingSettings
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
    @State private var saveFailed = false
    @State private var confirmDiscard = false
    @State private var addServiceRequest = 0
    @State private var addWorkplaceRequest = 0
    @State private var savingWorkplace = false
    @State private var showAddressClients = false
    let destination: SettingsDestination

    init(destination: SettingsDestination, state: AppState) {
        self.destination = destination
        _source = ObservedObject(wrappedValue: state)
        let draftState = AppState(backend: state.backend)
        draftState.registrationDraft = state.registrationDraft
        draftState.notifyBookingRequests = state.notifyBookingRequests
        draftState.notifyCancellations = state.notifyCancellations
        draftState.adoptCustomServices(from: state)
        _editor = StateObject(wrappedValue: draftState)
    }

    private var hasChanges: Bool {
        switch destination {
        case .notifications:
            return editor.notifyBookingRequests != source.notifyBookingRequests || editor.notifyCancellations != source.notifyCancellations
        case .profile, .hours:
            return editor.registrationDraft != source.registrationDraft
        default:
            return false
        }
    }

    private var hoursValid: Bool {
        let draft = editor.registrationDraft
        let start = BookingCalendar.minuteOfDay(draft.workStart)
        let end = BookingCalendar.minuteOfDay(draft.workEnd)
        let breakStart = BookingCalendar.minuteOfDay(draft.breakStart)
        let breakEnd = BookingCalendar.minuteOfDay(draft.breakEnd)
        guard !draft.selectedWeekdays.isEmpty, breakEnd > breakStart else { return false }
        let days = draft.selectedWeekdays.map { draft.hours(on: $0) }.map { (BookingCalendar.minuteOfDay($0.start), BookingCalendar.minuteOfDay($0.end)) }
        guard days.allSatisfy({ $0.1 > $0.0 }) else { return false }
        // With per-day hours the break only applies on days it fits into.
        return draft.dayHours.isEmpty ? end > start && breakStart >= start && breakEnd <= end : true
    }

    var body: some View {
        NavigationStack {
            content
                .disabled(savingWorkplace)
                .environmentObject(editor)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(destination.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(destination.isEditable && destination != .services && destination != .workplace ? Strings.Registration.cancel : Strings.Registration.done) {
                            if hasChanges { confirmDiscard = true } else { dismiss() }
                        }.disabled(savingWorkplace)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if destination == .services {
                        PrimaryButton(title: Strings.Registration.addService, style: .brand) {
                            addServiceRequest += 1
                        }
                        .padding(Spacing.lg)
                        .background(.bar)
                    } else if destination == .workplace {
                        PrimaryButton(title: L("places.add"), style: (editor.registrationDraft.workplaces ?? []).count < 30 ? .brand : .disabled) {
                            addWorkplaceRequest += 1
                        }.padding(Spacing.lg).background(.bar)
                    } else if destination.isEditable {
                        VStack(spacing: 8) {
                            if destination == .hours && (editor.registrationDraft.workIntervals ?? []).isEmpty {
                                Text(Strings.More.hoursValidationHint)
                                    .font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            PrimaryButton(title: Strings.More.saveChanges, style: destination == .hours && (editor.registrationDraft.workIntervals ?? []).isEmpty ? .disabled : .brand) {
                                Task {
                                    if destination == .notifications {
                                        source.notifyBookingRequests = editor.notifyBookingRequests
                                        source.notifyCancellations = editor.notifyCancellations
                                        dismiss()
                                    } else if await source.saveProfile(editor.registrationDraft) {
                                        if destination == .hours { SuccessBanner.show(L("banner.hoursUpdated")) }
                                        dismiss()
                                    } else if !source.profileSaveCancelled { saveFailed = true }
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
        .interactiveDismissDisabled(hasChanges || source.isBusy || savingWorkplace)
        .onChange(of: editor.registrationDraft.services) { services in
            guard destination == .services, services != source.registrationDraft.services else { return }
            Task {
                let before = source.registrationDraft.services
                var draft = source.registrationDraft
                draft.services = services
                if await source.saveProfile(draft) {
                    SuccessBanner.show(SuccessBanner.listChange(from: before, to: services,
                        added: L("banner.serviceAdded"), updated: L("banner.serviceUpdated"), deleted: L("banner.serviceDeleted")))
                    editor.registrationDraft = source.registrationDraft
                } else {
                    editor.registrationDraft.services = source.registrationDraft.services
                    saveFailed = true
                }
            }
        }
        .onChange(of: editor.registrationDraft) { draft in
            guard destination == .workplace, !savingWorkplace, draft != source.registrationDraft else { return }
            savingWorkplace = true
            let before = source.registrationDraft.workplaces ?? []
            Task {
                let saved = await source.saveProfile(draft)
                if saved {
                    SuccessBanner.show(SuccessBanner.listChange(from: before, to: draft.workplaces ?? [],
                        added: L("banner.addressAdded"), updated: L("banner.addressUpdated"), deleted: L("banner.addressDeleted")))
                }
                editor.registrationDraft = source.registrationDraft
                if !saved && !source.profileSaveCancelled { saveFailed = true }
                savingWorkplace = false
            }
        }
        .disabled(source.isBusy)
        .onDisappear { source.adoptCustomServices(from: editor) }
        .alert(L("places.review"), isPresented: Binding(
            get: { source.pendingAddressChange != nil && !showAddressClients },
            set: { _ in }
        )) {
            Button(L("places.showClients")) { showAddressClients = true }
            Button(L("places.cancel"), role: .cancel) {
                editor.registrationDraft = source.registrationDraft
                source.resolveAddressChange(false)
            }
        } message: { Text(L("places.reviewHint")) }
        .sheet(isPresented: $showAddressClients, onDismiss: {
            source.resolveAddressChange(false)
        }) {
            if let pending = source.pendingAddressChange {
                AddressChangeReviewView(preview: pending.preview, source: source) { confirmed in
                    if !confirmed { editor.registrationDraft = source.registrationDraft }
                    source.resolveAddressChange(confirmed)
                    showAddressClients = false
                }
            }
        }
        .alert(L("common.discardTitle"), isPresented: $confirmDiscard) {
            Button(L("common.discard"), role: .destructive) { dismiss() }
            Button(L("common.keepEditing"), role: .cancel) {}
        } message: {
            Text(L("common.discardMessage"))
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(source.lastError ?? L("backend.requestFailed")) }
    }

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .profile:
            AboutYouStepView()
        case .services: MyServicesStepView(showAddButton: false, addRequest: addServiceRequest)
        case .workplace: WorkplaceStepView(showAddButton: false, addRequest: addWorkplaceRequest)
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
        case .bookingSettings:
            ScrollView {
                Card {
                    BookingPageControl(state: source)
                }.padding(Spacing.lg)
            }
        case .bookingPage:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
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
    MoreView().appEnvironment(AppState())
}

/// Publication is explicit: a saved private profile does not publish a page.
private struct BookingPageControl: View {
    @ObservedObject var state: AppState
    @State private var saveFailed = false

    private var onlineHint: String { L("bookingPage.publicInfo") }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            setting(
                L("bookingPage.enabled"),
                hint: onlineHint,
                isOn: Binding(
                    get: { state.bookingPage?.enabled == true },
                    set: { enabled in Task { saveFailed = !(await state.setBookingPageEnabled(enabled)) } }
                )
            )
            setting(
                L("bookingPage.autoConfirm"),
                hint: L("bookingPage.approvalHint"),
                isOn: Binding(
                    get: { state.bookingPage?.autoConfirm ?? false },
                    set: { enabled in Task { saveFailed = !(await state.setAutoConfirmBookings(enabled)) } }
                )
            )
            setting(
                L("bookingPage.clientsOnly"),
                hint: L("bookingPage.clientsOnlyHint"),
                isOn: Binding(
                    get: { state.bookingPage?.clientsOnly ?? false },
                    set: { enabled in Task { saveFailed = !(await state.setClientsOnlyBookings(enabled)) } }
                )
            )
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(state.lastError ?? L("backend.requestFailed")) }
    }

    private func setting(_ title: String, hint: String, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle(title, isOn: isOn)
                .disabled(state.isBusy || !state.usesBackend)
            Text(hint)
                .font(AppFont.bodySmall)
                .foregroundColor(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

private struct AddressChangeReviewView: View {
    let preview: AddressPreview
    @ObservedObject var source: AppState
    let resolve: (Bool)->Void
    var body: some View {
        NavigationStack {
            VStack {
                    List(preview.affected) { item in
                        VStack(alignment:.leading,spacing:8) {
                            if let client=source.clientsStore.clients.first(where:{$0.id==item.clientId}) {
                                NavigationLink(item.clientName) { ClientDetailView(client:client, store:source.clientsStore, allowBooking:false).appEnvironment(source) }
                            } else { Text(item.clientName) }
                            Text(BookingCalendar.display(item.start,date:.abbreviated,time:.shortened))
                            Text(L("places.old")+": "+(item.oldWorkplace?.label ?? ""))
                            Text(L("places.new")+": "+(item.newWorkplace?.label ?? ""))
                        }
                    }
            }.navigationTitle(L("places.review")).navigationBarTitleDisplayMode(.inline)
                .safeAreaInset(edge:.bottom) {
                    VStack {
                        PrimaryButton(title:L("places.confirm"),style:.brand){resolve(true)}
                        Button(L("places.cancel")){resolve(false)}
                    }.padding(Spacing.lg).background(.bar)
                }
        }.interactiveDismissDisabled()
    }
}
