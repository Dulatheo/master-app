import Foundation
#if os(iOS)
import UIKit
import UserNotifications
#endif

/// A tapped push, parsed from its payload (see `docs/push-notifications.md`).
struct PushTap: Equatable {
    enum Kind: String { case bookingRequest = "booking_request", requestCancelled = "request_cancelled", bookingCancelled = "booking_cancelled" }
    var kind: Kind
    var notificationID: UUID?
    var eventID: UUID?

    init?(userInfo: [AnyHashable: Any]) {
        guard let raw = userInfo["type"] as? String, let kind = Kind(rawValue: raw) else { return nil }
        self.kind = kind
        notificationID = (userInfo["notificationId"] as? String).flatMap(UUID.init(uuidString:))
        eventID = (userInfo["eventId"] as? String).flatMap(UUID.init(uuidString:))
    }

    /// Cancellations open the visit; a new booking or request opens Home.
    var opensVisit: Bool { kind != .bookingRequest }
}

/// The visit a push opened, shown as the appointment sheet over the tabs.
struct PushVisit: Identifiable, Equatable { let id: UUID }

/// Push notifications on this phone: asking for permission, registering the APNs token for the
/// session, removing it when the permission is revoked, the phone's details, the icon badge,
/// what a tap opens, and the "notifications are off" banner on Home.
///
/// Everything here is local to the phone: the permission is read from the system on every launch
/// and return to the foreground, and the banner's "show again after" date is kept in `defaults`.
/// Android does the same (`PushCenter.kt`).
@MainActor
final class PushCenter: ObservableObject {
    /// The system permission is off: denied, or alerts turned off in Settings.
    @Published private(set) var permissionOff = false
    /// The master closed the banner; it stays hidden until this date.
    @Published private(set) var bannerHiddenUntil: Date?
    /// The visit sheet a tap asked for.
    @Published var openedVisit: PushVisit?

    private let repository: PushRepository
    private unowned let session: AuthSession
    private let router: AppRouter
    private let bookings: BookingsStore
    private let preferences: NotificationPreferences
    private let defaults: UserDefaults
    private var pendingTap: PushTap?
    private var isReady = false
    private var isRefreshing = false
    private var reportedEpoch: Int?
    /// Bumped when the badge is cleared, so an older "read" answer does not bring a count back.
    private var badgeGeneration = 0

    private static let hiddenUntilKey = "pushBannerHiddenUntil"
    private static let registeredKey = "pushDeviceRegistered"

    init(repository: PushRepository, session: AuthSession, router: AppRouter, bookings: BookingsStore,
         preferences: NotificationPreferences, defaults: UserDefaults = .standard) {
        self.repository = repository
        self.session = session
        self.router = router
        self.bookings = bookings
        self.preferences = preferences
        self.defaults = defaults
        bannerHiddenUntil = defaults.object(forKey: Self.hiddenUntilKey) as? Date
    }

    private var signedIn: Bool { session.backend?.credential != nil }

    /// Which session a piece of work started in; anything that answers after it changed is dropped.
    private struct SessionMark: Equatable { let epoch: Int; let master: UUID? }
    private var mark: SessionMark { SessionMark(epoch: session.sessionEpoch, master: session.backend?.credential?.masterID) }
    private func isCurrent(_ start: SessionMark) -> Bool { signedIn && mark == start }

    // MARK: - Banner

    /// Shown while the permission is off, unless the master closed it less than a month ago.
    func showsBanner(now: Date = Date()) -> Bool {
        permissionOff && (bannerHiddenUntil.map { now >= $0 } ?? true)
    }

    /// ✕ on the banner: hidden for one month.
    func dismissBanner(now: Date = Date()) {
        let until = Calendar.current.date(byAdding: .month, value: 1, to: now) ?? now.addingTimeInterval(30 * 86_400)
        bannerHiddenUntil = until
        defaults.set(until, forKey: Self.hiddenUntilKey)
    }

    /// The banner's button: the app's notification settings in the system Settings.
    func openSystemSettings() {
        #if os(iOS)
        let link: String
        if #available(iOS 16.0, *) { link = UIApplication.openNotificationSettingsURLString } else { link = UIApplication.openSettingsURLString }
        if let url = URL(string: link) { UIApplication.shared.open(url) }
        #endif
    }

    // MARK: - Session

    /// The main screen is up for a signed-in master (after sign-in, a restore, or a return to the
    /// foreground): checks the permission, keeps the token current, reports the phone once per
    /// session, reads the push settings, and handles a tap that arrived before the app was ready.
    func sessionReady() async {
        guard signedIn, !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        isReady = true
        let start = mark
        // Counted only once the server took it, so a failed report is sent again on the next return.
        if reportedEpoch != start.epoch, (try? await repository.reportDevice(Self.deviceInfo())) != nil, isCurrent(start) {
            reportedEpoch = start.epoch
        }
        if !preferences.isLoaded { await preferences.load() }
        await refreshPermission()
        guard isCurrent(start) else { return }
        if let tap = pendingTap { pendingTap = nil; await handle(tap) }
    }

    /// Sign-out or a 401: the server already dropped this session's device.
    func sessionDidEnd() {
        isReady = false
        reportedEpoch = nil
        pendingTap = nil
        openedVisit = nil
        defaults.set(false, forKey: Self.registeredKey)
        badgeGeneration += 1
        setBadge(0)
    }

    // MARK: - Permission and token

    /// Asks once, then follows what the master chose in Settings: a granted permission
    /// (re)registers the token, a revoked one removes this phone from the server.
    func refreshPermission() async {
        #if os(iOS)
        let center = UNUserNotificationCenter.current()
        var settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined && signedIn {
            _ = try? await center.requestAuthorization(options: [.alert, .badge, .sound])
            settings = await center.notificationSettings()
        }
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            permissionOff = settings.alertSetting == .disabled
            if signedIn { UIApplication.shared.registerForRemoteNotifications() }
        case .denied:
            permissionOff = true
            await unregister()
        default:
            permissionOff = false
        }
        #endif
    }

    /// The APNs token arrived (on every launch while the permission is on).
    func didRegister(token: Data) async {
        guard signedIn else { return }
        let hex = token.map { String(format: "%02x", $0) }.joined()
        #if DEBUG
        let environment = "sandbox"
        #else
        let environment = "production"
        #endif
        // Set before the request: if the server stored the token but the answer was lost, a later
        // revoke still removes it (the DELETE is harmless when there is nothing to remove).
        defaults.set(true, forKey: Self.registeredKey)
        try? await repository.registerDevice(token: hex, apnsEnvironment: environment)
        // A revoke that finished while this request ran removed nothing it stored: mark it again and look once more.
        guard signedIn else { return }
        defaults.set(true, forKey: Self.registeredKey)
        #if os(iOS)
        if await UNUserNotificationCenter.current().notificationSettings().authorizationStatus == .denied { await unregister() }
        #endif
    }

    private func unregister() async {
        guard signedIn, defaults.bool(forKey: Self.registeredKey) else { return }
        do {
            try await repository.unregisterDevice()
            defaults.set(false, forKey: Self.registeredKey)
        } catch {}
    }

    // MARK: - Taps and the badge

    /// A push was tapped. Before the main screen is up (a cold start, a restore) it waits for `sessionReady`.
    func didTap(_ tap: PushTap) async {
        guard isReady, signedIn else { pendingTap = tap; return }
        await handle(tap)
    }

    /// A push arrived while the app is open: the lists catch up.
    func didReceiveInForeground() async {
        guard signedIn else { return }
        await session.refreshWorkspace()
    }

    /// The notifications tab is open: the master has seen them.
    func inboxOpened() {
        badgeGeneration += 1
        setBadge(0)
    }

    private func handle(_ tap: PushTap) async {
        let start = mark
        let generation = badgeGeneration
        if let id = tap.notificationID, let unread = try? await repository.markRead(id),
           isCurrent(start), generation == badgeGeneration {
            setBadge(unread)
        }
        guard isCurrent(start) else { return }
        guard tap.opensVisit, let eventID = tap.eventID else {
            router.go(to: .home)
            await session.refreshWorkspace()
            return
        }
        // The visit is usually loaded already; only one that is not is read from the server.
        if bookings.booking(id: eventID) == nil {
            guard let event = try? await repository.booking(eventID), isCurrent(start) else { return }
            bookings.upsert(event)
        }
        openedVisit = PushVisit(id: eventID)
    }

    private func setBadge(_ count: Int) {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            UNUserNotificationCenter.current().setBadgeCount(count)
        } else {
            UIApplication.shared.applicationIconBadgeNumber = count
        }
        #endif
    }

    // MARK: - The phone

    static func deviceInfo() -> DeviceInfo {
        let bundle = Bundle.main.infoDictionary ?? [:]
        let version = bundle["CFBundleShortVersionString"] as? String ?? "?"
        let build = bundle["CFBundleVersion"] as? String ?? "?"
        #if os(iOS)
        let os = "iOS " + UIDevice.current.systemVersion
        #else
        let os = ProcessInfo.processInfo.operatingSystemVersionString
        #endif
        return DeviceInfo(deviceModel: String(modelIdentifier().prefix(100)), osVersion: String(os.prefix(50)),
                          appVersion: String("\(version) (\(build))".prefix(50)))
    }

    /// "iPhone15,2"; the simulator reports the model it runs as.
    private static func modelIdentifier() -> String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return simulated }
        var info = utsname()
        uname(&info)
        return withUnsafeBytes(of: &info.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
