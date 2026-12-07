import SwiftUI
import UIKit

/// Settings, built strictly to the final design (no Subscription /
/// Payment method rows -- those were in an earlier draft and were
/// deliberately cut). Several values here read straight off
/// `ProfileStore.draft` (services count, workplace address,
/// work hours, profile name) instead of the prototype's
/// hardcoded example values, since that data now genuinely exists from
/// Registration.
struct MoreView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var bookingSettings: BookingSettingsStore
    @EnvironmentObject private var bookingsStore: BookingsStore
    @EnvironmentObject private var historyStore: HistoryStore
    @EnvironmentObject private var promotionsStore: PromotionsStore
    @EnvironmentObject private var clientsStore: ClientsStore
    @EnvironmentObject private var subscription: SubscriptionStore
    @EnvironmentObject private var session: AuthSession
    @State private var showQRSheet = false
    @State private var destination: SettingsDestination?
    @State private var confirmLogOut = false
    @State private var isSitePresented = false
    @State private var isTourPresented = false
    @State private var saveFailed = false
    @State private var isPaywallPresented = false
    @State private var isSubscriptionShown = false

    private var draft: RegistrationDraft { profile.draft }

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

    private var bookingSlug: String { bookingSettings.bookingURL?.absoluteString ?? "" }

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
                .task { await bookingSettings.loadPage() }
                .task { await subscription.load() }
                .navigationDestination(isPresented: $isSubscriptionShown) { SubscriptionView(store: subscription) }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .sheet(item: $destination) { destination in
            SettingsDetailSheet(destination: destination, source: dependencies)
        }
        .fullScreenCover(isPresented: $isPaywallPresented) {
            PaywallView(store: subscription, onShowSubscription: { isSubscriptionShown = true })
        }
        .fullScreenCover(isPresented: $isTourPresented) {
            OnboardingView { isTourPresented = false }
        }
        .fullScreenCover(isPresented: $isSitePresented) {
            SafariView(url: AppInfo.siteURL(language: SupportViewModel.appLanguage)).ignoresSafeArea()
        }
        .alert(Strings.More.logOutConfirmTitle, isPresented: $confirmLogOut) {
            Button(Strings.More.logOut, role: .destructive) {
                Task { saveFailed = !(await session.signOut()) }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
        .onAppear { presentBookingSettingsIfNeeded(); presentSubscriptionIfNeeded() }
        .onChange(of: router.openBookingSettings) { _ in presentBookingSettingsIfNeeded() }
        .onChange(of: router.openSubscription) { _ in presentSubscriptionIfNeeded() }
    }

    private func presentSubscriptionIfNeeded() {
        guard router.openSubscription else { return }
        router.openSubscription = false
        destination = nil
        isSubscriptionShown = true
    }

    private func presentBookingSettingsIfNeeded() {
        guard router.openBookingSettings else { return }
        router.openBookingSettings = false
        destination = .bookingSettings
    }

    private var settingsContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                profileCard
                if bookingSettings.bookingPage?.enabled == true, bookingSettings.bookingURL != nil {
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
                if let url = bookingSettings.bookingURL {
                    ShareLink(item: Strings.More.shareMessage(url)) { linkPill(Strings.More.share, foreground: .white, background: AppColor.brand) }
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
        if session.usesBackend {
            count = bookingsStore.monthDone
        } else {
            count = AppointmentHistory.entries(bookingsStore.bookings, cancelled: bookingsStore.cancelledAppointmentIDs,
                                               noShow: bookingsStore.noShowAppointmentIDs, period: .all)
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
            subscriptionRow
            rowDivider
            NavigationLink {
                ReportsView(repository: dependencies.reportsRepository) { month in
                    AnyView(ExpensesView(repository: dependencies.expensesRepository, requests: session, month: month))
                }
            } label: { rowLabel(Strings.Report.title, value: nil, badge: Strings.Report.new) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("more-report")
            rowDivider
            NavigationLink { HistoryView(store: historyStore, bookings: bookingsStore) } label: { rowLabel(L("history.title"), value: historyValue) }
                .buttonStyle(.plain)
            rowDivider
            settingsRow(.services, value: "\(draft.services.count)")
            rowDivider
            NavigationLink { PromotionsView(store: promotionsStore) } label: {
                rowLabel(L("promotions.title"), value: promotionsStore.activeCount > 0 ? "\(promotionsStore.activeCount)" : nil, discountIcon: true,
                         premium: subscription.isLocked)
            }
            .buttonStyle(.plain)
            .task { await promotionsStore.load() }
            rowDivider
            NavigationLink {
                ExpensesView(repository: dependencies.expensesRepository, requests: session)
            } label: { rowLabel(Strings.Expenses.title, value: nil) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("more-expenses")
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
            NavigationLink { ClientGroupsView(store: clientsStore) } label: { rowLabel(L("more.clientGroups"), value: nil, premium: subscription.isLocked) }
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
            // Shows the intro slides again; they close back to More.
            Button { isTourPresented = true } label: { rowLabel(Strings.More.appTour, value: nil) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("more-app-tour")
            rowDivider
            // About opens jazu.me in an in-app Safari page; the row shows the installed version.
            Button { isSitePresented = true } label: { rowLabel(Strings.More.about, value: AppInfo.version) }
                .buttonStyle(.plain)
                .accessibilityIdentifier("more-about")
        }
    }

    private var rowDivider: some View { Rectangle().fill(Self.rowDivider).frame(height: 1) }

    private func settingsRow(_ target: SettingsDestination, value: String? = nil) -> some View {
        Button { destination = target } label: { rowLabel(target.title, value: value) }
            .buttonStyle(.plain)
    }

    /// Subscription: the plan at a glance. Without a running plan the tap goes straight to the paywall.
    private var subscriptionRow: some View {
        Button {
            if subscription.status?.isRunning == true { isSubscriptionShown = true } else { isPaywallPresented = true }
        } label: {
            HStack(spacing: 9) {
                Text(Strings.Subscription.title).font(.system(size: 14.5, weight: .medium)).foregroundColor(AppColor.ink)
                Spacer(minLength: 8)
                if subscription.plan == nil && subscription.phase != .failed {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Color(hex: 0xEEF1F0)).frame(width: 120, height: 14)
                        .accessibilityHidden(true)
                } else {
                    let (value, color) = subscriptionValue
                    Text(value).font(.system(size: 13)).foregroundColor(color).lineLimit(1)
                }
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(AppColor.chevron)
            }
            .padding(.vertical, 14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("more-subscription")
    }

    private var subscriptionValue: (String, Color) {
        guard let plan = subscription.plan else { return (Strings.Subscription.moreFailed, Color(hex: 0xB0532F)) }
        let until = plan.expiresAt.map { SubscriptionFormat.shortDate($0) } ?? ""
        switch plan.status {
        case .free: return (Strings.Subscription.moreFree, AppColor.textMuted)
        case .trial: return (Strings.Subscription.moreTrial(until), AppColor.brandDark)
        case .active: return (Strings.Subscription.morePremium(until), AppColor.brandDark)
        case .canceled: return (Strings.Subscription.morePremium(until), AppColor.textMuted)
        case .expired: return (Strings.Subscription.moreExpired, Color(hex: 0xB0532F))
        }
    }

    private func rowLabel(_ title: String, value: String?, discountIcon: Bool = false, badge: String? = nil, premium: Bool = false) -> some View {
        HStack(spacing: 9) {
            if discountIcon {
                PriceTagIcon(size: 15, color: DiscountStyle.text)
                    .frame(width: 26, height: 26)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(DiscountStyle.fill))
            }
            Text(title)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(AppColor.ink)
            if let badge {
                Text(badge)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(AppColor.brand))
            }
            if premium { PremiumBadge() }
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
    case profile, services, workplace, hours, notifications, bookingSettings, bookingPage, language, support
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
        }
    }
    var isEditable: Bool {
        switch self {
        case .profile, .services, .workplace, .hours, .notifications: return true
        default: return false
        }
    }
}

/// Opens the same "Work schedule" editor as More, for day-off notices on Home and Schedule.
struct WorkScheduleButton: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @State private var isPresented = false

    var body: some View {
        Button(Strings.Schedule.openWorkSchedule) { isPresented = true }
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(Color(hex: 0x0B7A58))
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(AppColor.brandTint))
            .sheet(isPresented: $isPresented) {
                SettingsDetailSheet(destination: .hours, source: dependencies)
            }
    }
}

/// Registration fields are reused against an isolated in-memory draft.
/// Cancel discards edits; Save commits once without replaying registration.
private struct SettingsDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var editor: SettingsEditor
    @ObservedObject private var localization = LocalizationManager.shared
    @State private var saveFailed = false
    @State private var confirmDiscard = false
    @State private var addServiceRequest = 0
    @State private var addWorkplaceRequest = 0
    @State private var savingWorkplace = false
    @State private var isPaywallPresented = false
    @State private var showAddressClients = false
    @State private var confirmDeleteAccount = false
    @State private var deletion: AccountDeletionViewModel?
    @State private var showDeletionCode = false
    @State private var deletionRequestError: String?
    let destination: SettingsDestination

    init(destination: SettingsDestination, source: AppDependencies) {
        self.destination = destination
        _editor = StateObject(wrappedValue: SettingsEditor(source: source))
    }

    /// The real state; the edits live in `editor.copy`.
    private var source: AppDependencies { editor.source }
    private var editedDraft: RegistrationDraft {
        get { editor.copy.profile.draft }
        nonmutating set { editor.copy.profile.draft = newValue }
    }
    private var editedNotifications: NotificationPreferences { editor.copy.notificationPreferences }

    private var hasChanges: Bool {
        switch destination {
        case .notifications:
            return editedNotifications.notifyBookingRequests != source.notificationPreferences.notifyBookingRequests
                || editedNotifications.notifyCancellations != source.notificationPreferences.notifyCancellations
                || editedNotifications.notifyConfirmations != source.notificationPreferences.notifyConfirmations
        case .profile, .hours:
            return editedDraft != source.profile.draft
        default:
            return false
        }
    }

    private var hoursValid: Bool {
        let draft = editedDraft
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
                .navigationDestination(isPresented: $showDeletionCode) {
                    if let deletion {
                        VerificationCodeStepView(type: .deleteAccount, source: deletion)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbarColorScheme(.light, for: .navigationBar)
                    }
                }
                // The edited copy of what the content reads; the saves and their errors belong to `source`.
                .environmentObject(editor.copy)
                .environmentObject(editor.copy.session)
                .environmentObject(editor.copy.profile)
                .environmentObject(editor.copy.bookingSettingsStore)
                .environmentObject(editor.copy.notificationPreferences)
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
                        PrimaryButton(title: L("places.add"), style: (editedDraft.workplaces ?? []).count < 30 ? .brand : .disabled) {
                            // The server refuses more places than the master already has, beyond one, without Premium.
                            if source.subscriptionStore.isLocked && !(editedDraft.workplaces ?? []).isEmpty {
                                isPaywallPresented = true
                            } else {
                                addWorkplaceRequest += 1
                            }
                        }.padding(Spacing.lg).background(.bar)
                    } else if destination.isEditable {
                        VStack(spacing: 8) {
                            if destination == .hours && (editedDraft.workIntervals ?? []).isEmpty {
                                Text(Strings.More.hoursValidationHint)
                                    .font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            if destination == .profile {
                                Button(Strings.Account.deleteButton, role: .destructive) { confirmDeleteAccount = true }
                                    .font(AppFont.body)
                                    .foregroundColor(AppColor.destructive)
                                    .padding(.bottom, 4)
                            }
                            PrimaryButton(title: Strings.More.saveChanges, style: destination == .hours && (editedDraft.workIntervals ?? []).isEmpty ? .disabled : .brand) {
                                Task {
                                    if destination == .notifications {
                                        if await source.notificationPreferences.save(editedNotifications.settings) { dismiss() } else { saveFailed = true }
                                    } else if await source.profile.save(editedDraft) {
                                        if destination == .hours { SuccessBanner.show(L("banner.hoursUpdated")) }
                                        dismiss()
                                    } else if !source.profile.profileSaveCancelled { saveFailed = true }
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
        .interactiveDismissDisabled(hasChanges || source.session.isBusy || savingWorkplace)
        .premiumPaywall(isPresented: $isPaywallPresented, store: source.subscriptionStore) { dismiss(); source.router.showSubscription() }
        .onChange(of: editedDraft.services) { services in
            guard destination == .services, services != source.profile.draft.services else { return }
            Task {
                let before = source.profile.draft.services
                var draft = source.profile.draft
                draft.services = services
                if await source.profile.save(draft) {
                    SuccessBanner.show(SuccessBanner.listChange(from: before, to: services,
                        added: L("banner.serviceAdded"), updated: L("banner.serviceUpdated"), deleted: L("banner.serviceDeleted")))
                    editedDraft = source.profile.draft
                } else {
                    editedDraft.services = source.profile.draft.services
                    saveFailed = true
                }
            }
        }
        .onChange(of: editedDraft) { draft in
            guard destination == .workplace, !savingWorkplace, draft != source.profile.draft else { return }
            savingWorkplace = true
            let before = source.profile.draft.workplaces ?? []
            Task {
                let saved = await source.profile.save(draft)
                if saved {
                    SuccessBanner.show(SuccessBanner.listChange(from: before, to: draft.workplaces ?? [],
                        added: L("banner.addressAdded"), updated: L("banner.addressUpdated"), deleted: L("banner.addressDeleted")))
                }
                editedDraft = source.profile.draft
                if !saved && !source.profile.profileSaveCancelled { saveFailed = true }
                savingWorkplace = false
            }
        }
        .disabled(source.session.isBusy)
        .onDisappear { editor.adoptBack() }
        .alert(L("places.review"), isPresented: Binding(
            get: { source.profile.pendingAddressChange != nil && !showAddressClients },
            set: { _ in }
        )) {
            Button(L("places.showClients")) { showAddressClients = true }
            Button(L("places.cancel"), role: .cancel) {
                editedDraft = source.profile.draft
                source.profile.resolveAddressChange(false)
            }
        } message: { Text(L("places.reviewHint")) }
        .sheet(isPresented: $showAddressClients, onDismiss: {
            source.profile.resolveAddressChange(false)
        }) {
            if let pending = source.profile.pendingAddressChange {
                AddressChangeReviewView(preview: pending.preview, source: source, clients: source.clientsStore) { confirmed in
                    if !confirmed { editedDraft = source.profile.draft }
                    source.profile.resolveAddressChange(confirmed)
                    showAddressClients = false
                }
            }
        }
        .alert(Strings.Account.deleteWarningTitle, isPresented: $confirmDeleteAccount) {
            Button(Strings.Account.deleteWarningConfirm, role: .destructive) {
                let viewModel = AccountDeletionViewModel.make(source)
                Task {
                    if await viewModel.requestCode() {
                        deletion = viewModel
                        showDeletionCode = true
                    } else {
                        deletionRequestError = viewModel.lastError
                    }
                }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: {
            Text(Strings.Account.deleteWarningMessage)
        }
        .alert(L("backend.errorTitle"), isPresented: Binding(get: { deletionRequestError != nil }, set: { if !$0 { deletionRequestError = nil } })) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(deletionRequestError ?? L("backend.requestFailed")) }
        .alert(L("common.discardTitle"), isPresented: $confirmDiscard) {
            Button(L("common.discard"), role: .destructive) { dismiss() }
            Button(L("common.keepEditing"), role: .cancel) {}
        } message: {
            Text(L("common.discardMessage"))
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(source.session.lastError ?? L("backend.requestFailed")) }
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
                // The toggles do nothing while the phone blocks the app's notifications; this card stays until they are on.
                if source.push.permissionOff {
                    PushDisabledBanner(push: source.push, dismissible: false)
                        .padding([.horizontal, .top], Spacing.lg)
                }
                Card {
                    VStack(alignment: .leading, spacing: 18) {
                        Toggle(Strings.More.notifyBookingRequestsToggle, isOn: Binding(
                            get: { editedNotifications.notifyBookingRequests }, set: { editedNotifications.notifyBookingRequests = $0 }))
                        Toggle(Strings.Notifications.filterCancellations, isOn: Binding(
                            get: { editedNotifications.notifyCancellations }, set: { editedNotifications.notifyCancellations = $0 }))
                        Toggle(Strings.More.notifyConfirmationsToggle, isOn: Binding(
                            get: { editedNotifications.notifyConfirmations }, set: { editedNotifications.notifyConfirmations = $0 }))
                        Text(Strings.More.notificationsHint)
                            .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    }
                }.padding(Spacing.lg)
            }
            // The toggles live on the server; a sheet opened before they arrived shows them once read.
            .task {
                guard !source.notificationPreferences.isLoaded else { return }
                let before = source.notificationPreferences.settings
                await source.notificationPreferences.load()
                if editedNotifications.settings == before { editedNotifications.adopt(from: source.notificationPreferences) }
            }
        case .bookingSettings:
            ScrollView {
                VStack(spacing: 10) {
                    Card {
                        // The editor copy is in the environment; the saves and their errors belong to `source`.
                        BookingSettingsView(viewModel: BookingSettingsViewModel(store: source.bookingSettingsStore), session: source.session)
                    }
                    // The reminders' "Write to the master" button, with its own saves.
                    // Reminders to clients: when they go out by default, and the "Write to the master" button.
                    Card {
                        VStack(alignment: .leading, spacing: 18) {
                            ReminderDefaultSection(store: source.reminderSettings, session: source.session,
                                                   subscription: source.subscriptionStore) { isPaywallPresented = true }
                            ClientContactSection(repository: source.clientContactRepository, session: source.session,
                                                 subscription: source.subscriptionStore) { isPaywallPresented = true }
                        }
                    }
                }.padding(Spacing.lg)
            }
        case .bookingPage:
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if source.bookingSettingsStore.bookingPage?.enabled == true, let url = source.bookingSettingsStore.bookingURL {
                        Text(url.absoluteString).textSelection(.enabled)
                        ShareLink(item: Strings.More.shareMessage(url)) { Text(Strings.More.share) }
                    }
                    ForEach(source.newAppointmentStore.catalog) { service in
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
            SupportView(session: source.session)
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
}

#Preview {
    MoreView().appEnvironment(AppDependencies())
}

private struct AddressChangeReviewView: View {
    let preview: AddressPreview
    let source: AppDependencies
    @ObservedObject var clients: ClientsStore
    let resolve: (Bool)->Void
    var body: some View {
        NavigationStack {
            VStack {
                    List(preview.affected) { item in
                        VStack(alignment:.leading,spacing:8) {
                            if let client=clients.clients.first(where:{$0.id==item.clientId}) {
                                NavigationLink(item.clientName) { ClientDetailView(client:client, store:clients, bookings:source.bookingsStore, allowBooking:false).appEnvironment(source) }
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
