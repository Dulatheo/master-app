import Foundation

/// Connects the session to the screens' state: what a sign-in, a restore, a Home response or a
/// sign-out change in navigation, onboarding and the profile. It holds no state of its own.
@MainActor
final class AppSessionHost: SessionHost {
    private let router: AppRouter
    private let registration: RegistrationFlow
    private let profile: ProfileStore
    private let notifications: NotificationPreferences
    private let push: PushCenter

    init(router: AppRouter, registration: RegistrationFlow, profile: ProfileStore, notifications: NotificationPreferences, push: PushCenter) {
        self.router = router
        self.registration = registration
        self.profile = profile
        self.notifications = notifications
        self.push = push
    }

    func sessionDidRequestCode() { router.advanceAuthStep() }

    func sessionDidSignInPreview() { registration.beginRegistration() }

    func sessionDidVerify(_ master: BackendMaster) {
        router.isVerificationCodePresented = false
        profile.takeVerified(master.profile)
        router.screen = master.profileComplete ? .home : .registration
    }

    func sessionWillRestore() {
        if !registration.hasSeenIntro { registration.finishIntro() }
    }

    func sessionDidOpen(profileComplete: Bool) {
        router.screen = profileComplete ? .home : .registration
    }

    func sessionDidLoadHome(_ master: BackendMaster) {
        profile.applyHome(master)
    }

    func sessionDidEnd() {
        profile.reset()
        router.reset()
        registration.reset()
        notifications.reset()
        push.sessionDidEnd()
    }
}
