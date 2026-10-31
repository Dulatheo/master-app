import Foundation

/// Host-side checks of the router, the onboarding and registration flow, and the session hooks that
/// move them: the intro, the registration steps, the "All set" screen, sign-out, and the two ways a
/// server profile reaches the draft (a verified code, a Home response).
@main
struct RegistrationFlowTests {
    private static func check(_ condition: Bool, _ message: String) { if !condition { fatalError(message) } }

    private static func master(phone: String, complete: Bool, profile: RegistrationDraft?) throws -> BackendMaster {
        var object: [String: Any] = ["id": UUID().uuidString, "phone": phone, "profileComplete": complete]
        if let profile { object["profile"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(BackendProfile(profile))) }
        return try JSONDecoder().decode(BackendMaster.self, from: JSONSerialization.data(withJSONObject: object))
    }

    @MainActor
    static func main() async throws {
        let introKey = "onboarding.introSeen"

        // The intro runs once per install and is remembered.
        UserDefaults.standard.removeObject(forKey: introKey)
        let first = AppDependencies()
        check(!first.registration.hasSeenIntro, "A fresh install has not seen the intro")
        first.registration.finishIntro()
        check(first.registration.hasSeenIntro && UserDefaults.standard.bool(forKey: introKey), "Finishing the intro is remembered")
        check(AppDependencies().registration.hasSeenIntro, "A later launch skips the intro")

        // Restoring a signed-in install counts the intro as seen.
        UserDefaults.standard.removeObject(forKey: introKey)
        let state = AppDependencies()
        let host = state.session.host!
        check(!state.registration.hasSeenIntro, "The intro is pending before a restore")
        host.sessionWillRestore()
        check(state.registration.hasSeenIntro && UserDefaults.standard.bool(forKey: introKey), "A restore marks the intro seen")

        // Registration: it replaces Auth, completing it opens Home with the "All set" screen.
        let router = state.router
        let registration = state.registration
        check(router.screen == .auth, "The app starts on Auth")
        registration.beginRegistration()
        check(router.screen == .registration, "Registration replaces Auth")
        router.advanceAuthStep()
        registration.registrationStep = .workplace
        registration.completeRegistration()
        check(router.screen == .home && registration.isRegistrationDonePresented && registration.registrationStep == .aboutYou && !router.isVerificationCodePresented,
              "Completing registration opens Home with the All set screen, the first step and no code step")
        registration.leaveRegistrationDone(to: .schedule)
        check(router.screen == .schedule && !registration.isRegistrationDonePresented, "Leaving the All set screen goes where it was asked")
        router.go(to: .more)
        check(router.screen == .more, "Navigation goes to the asked screen")

        // The profile reaches the draft in two ways. Seed it from a Home response first.
        let profile = state.profile
        var seed = RegistrationDraft()
        seed.firstName = "Seed"
        seed.services = [MockService(name: "Cut", duration: "30 мин", price: "1 000 ₸")]
        host.sessionDidLoadHome(try master(phone: "+77000000001", complete: true, profile: seed))
        check(profile.masterPhone == "+77000000001" && profile.draft.firstName == "Seed" && profile.draft.services.map(\.name) == ["Cut"], "Home sets the phone and the profile")
        profile.draft.customDurations = ["45 мин"]

        // A verified code replaces the draft with the server's profile on a fresh draft and leaves the phone.
        var verified = RegistrationDraft()
        verified.firstName = "Verified"
        router.advanceAuthStep()
        host.sessionDidVerify(try master(phone: "+77000000002", complete: true, profile: verified))
        check(profile.draft.firstName == "Verified" && profile.draft.services.isEmpty, "Verification takes the verified profile")
        check(profile.draft.customDurations.isEmpty, "Verification drops fields that only live on the device")
        check(profile.masterPhone == "+77000000001", "Verification leaves the phone to Home")
        check(router.screen == .home && !router.isVerificationCodePresented, "A complete profile opens Home and closes the code step")

        // A Home response keeps the device-only fields and takes the phone.
        profile.draft.customDurations = ["50 мин"]
        host.sessionDidLoadHome(try master(phone: "+77000000003", complete: true, profile: verified))
        check(profile.masterPhone == "+77000000003" && profile.draft.customDurations == ["50 мин"] && profile.draft.firstName == "Verified",
              "Home takes the phone and keeps the device-only fields")

        // A verification without a profile keeps the draft and opens Registration.
        router.advanceAuthStep()
        host.sessionDidVerify(try master(phone: "+77000000004", complete: false, profile: nil))
        check(profile.draft.firstName == "Verified" && profile.draft.customDurations == ["50 мин"], "Verification without a profile keeps the draft")
        check(router.screen == .registration && !router.isVerificationCodePresented, "An incomplete profile opens Registration")
        host.sessionDidOpen(profileComplete: true)
        check(router.screen == .home, "A restore with a complete profile opens Home")

        // The settings sheet edits an isolated copy: edits stay in the copy, the custom services and the phone come back.
        let editor = SettingsEditor(source: state)
        check(editor.copy.profile.draft.firstName == "Verified" && editor.copy.profile.masterPhone == profile.masterPhone, "The copy starts from the source's draft and phone")
        editor.copy.profile.draft.firstName = "Edited"
        editor.copy.notificationPreferences.notifyCancellations = false
        check(profile.draft.firstName == "Verified" && state.notificationPreferences.notifyCancellations, "Edits stay in the copy")
        var changes = 0
        let subscription = editor.objectWillChange.sink { changes += 1 }
        state.profile.draft.customDurations = ["55 мин"]
        editor.copy.profile.draft.lastName = "Changed"
        check(changes >= 2, "The editor redraws when either side changes")
        subscription.cancel()
        _ = await editor.copy.bookingSettingsStore.addCustomService(named: "wax")
        editor.adoptBack()
        check(state.bookingSettingsStore.customServices.map(\.name) == ["wax"], "The copy hands its custom services back")

        // Sign-out clears the private state and keeps the intro seen.
        router.openBookingSettings = true
        router.advanceAuthStep()
        registration.registrationStep = .myServices
        registration.completeRegistration()
        registration.registrationStep = .workingHours
        state.notificationPreferences.notifyBookingRequests = false
        state.notificationPreferences.notifyCancellations = false
        check(await state.session.signOut(), "A mock sign-out succeeds")
        check(router.screen == .auth && !router.openBookingSettings && !router.isVerificationCodePresented, "Sign-out returns to Auth and clears the navigation requests")
        check(!registration.isRegistrationDonePresented && registration.registrationStep == .aboutYou, "Sign-out clears the registration progress")
        check(profile.masterPhone.isEmpty && profile.draft.firstName.isEmpty && profile.draft.customDurations.isEmpty,"Sign-out clears the phone and the draft")
        check(state.notificationPreferences.notifyBookingRequests && state.notificationPreferences.notifyCancellations, "Sign-out resets the notification toggles")
        check(registration.hasSeenIntro, "Sign-out keeps the intro seen")
        UserDefaults.standard.removeObject(forKey: introKey)
        print("Registration flow: intro, steps, All set, profile hooks and sign-out passed")
    }
}
