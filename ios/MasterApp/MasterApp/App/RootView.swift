import SwiftUI

/// Owns the app's dependencies and routes to the current `Screen`.
struct RootView: View {
    @StateObject private var dependencies: AppDependencies

    init(preview: Bool = false) {
        _dependencies = StateObject(wrappedValue: AppDependencies(backend: preview ? nil : BackendClient()))
    }

    var body: some View {
        RootContent()
            .appEnvironment(dependencies)
            .onAppear { AppDelegate.shared?.attach(dependencies.push) }
    }
}

/// Routes to the current `Screen`. Deliberately exhaustive (no `default`
/// branch): every `Screen` case now has a real view, so if a future case
/// is added without wiring it up here, this fails to compile instead of
/// silently showing nothing.
///
/// Registration is a root destination here, not a modal over Auth. That
/// way Confirm replaces phone/code with the registration flow, and
/// finishing it replaces registration with the tab shell -- nothing
/// slides back down onto the auth screens.
///
/// The one-time intro slides precede Auth, and the "All set" screen sits
/// between Registration and Main.
///
/// Cross-fades only fire when the *root destination* changes (Intro, Auth,
/// Registration, Done, Main). Tab switches inside MainTabShell stay instant.
private struct RootContent: View {
    @EnvironmentObject private var updates: AppUpdateModel
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var registration: RegistrationFlow
    @EnvironmentObject private var push: PushCenter
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var localization = LocalizationManager.shared
    /// Static launch icon covering the initial session restore.
    @State private var isSplashVisible = true

    var body: some View {
        ZStack {
            if !updates.checked {
                ProgressView()
            } else if let offer = updates.offer {
                AppUpdateView(model: updates, offer: offer)
            } else if session.isRestoringSession {
                VStack(spacing: 18) {
                    if let error = session.startupError {
                        Text(error).multilineTextAlignment(.center)
                        Button(L("backend.retry")) { Task { await session.restoreSession() } }
                    } else {
                        ProgressView(L("backend.loading"))
                    }
                }
                .padding(Spacing.lg)
            } else {
                switch destination {
                case .intro:
                    OnboardingView()
                        .transition(.opacity)
                case .auth:
                    AuthView()
                        .transition(.opacity)
                case .registration:
                    RegistrationView()
                        .transition(.opacity)
                case .registrationDone:
                    RegistrationDoneView()
                        .transition(.opacity)
                case .main:
                    MainTabShell()
                        .transition(.opacity)
                }
            }
        }
        // Forces every already-rendered Text/label in the switch above to
        // re-evaluate against the newly active language -- `Strings.*`
        // values are computed properties, but SwiftUI still needs a
        // reason to redraw views it already built. The dependencies
        // live on `RootView`, not inside this identified subtree, so
        // switching languages mid-session doesn't lose them.
        .id(localization.currentLanguage)
        .animation(isSplashVisible ? nil : .easeInOut(duration: 0.3), value: destination)
        .background(AppColor.screenBackground.ignoresSafeArea())
        // Our palette is deliberately light; system chrome must match it.
        .preferredColorScheme(.light)
        .tint(AppColor.brand)
        .environment(\.calendar, BookingCalendar.calendar)
        .environment(\.timeZone, BookingCalendar.calendar.timeZone)
        .disabled(session.isBusy && updates.offer == nil)
        .overlay {
            if updates.offer == nil && session.isBusy && !session.isRestoringSession {
                ProgressView().padding(20).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .safeAreaInset(edge: .top) {
            if let warning = session.syncWarning, isMainReady {
                HStack {
                    Text(warning).font(.caption)
                    Button(L("backend.retry")) { Task { await session.refreshWorkspace() } }
                }.padding(12).background(AppColor.brandTint)
            }
        }
        // Full screen even while the root is just the small loading view.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            if isSplashVisible {
                SplashView(isLoading: !updates.checked || (updates.offer == nil && session.isRestoringSession && session.startupError == nil)) {
                    isSplashVisible = false
                }
            }
        }
        .task {
            // City list for the profile/address screens is parsed off the main thread ahead of use.
            Task.detached(priority: .utility) { _ = KZLocations.cities }
            await updates.check()
            if updates.checked && updates.offer == nil { await session.restoreSession() }
        }
        .onChange(of: updates.offer == nil) { allowed in
            if allowed && updates.checked { Task { await session.restoreSession() } }
        }
        .onChange(of: scenePhase) { phase in
            guard phase == .active else { return }
            Task {
                await updates.check()
                if updates.checked && updates.offer == nil { await session.refreshWorkspace() }
            }
            // The master may have turned notifications on or off in Settings meanwhile.
            if isMainReady { Task { await push.sessionReady() } }
        }
        // Signed in with a finished profile: the permission, the token and a tap waiting from a cold start.
        .onChange(of: isMainReady) { ready in
            if ready { Task { await push.sessionReady() } }
        }
        .onAppear {
            if isMainReady { Task { await push.sessionReady() } }
        }
    }

    /// The tabs are up with the workspace loaded.
    private var isMainReady: Bool { updates.checked && updates.offer == nil && destination == .main && !session.isRestoringSession }

    /// Coarser than `Screen`: the three mutually exclusive roots. Using
    /// this as the animation key avoids fading MainTabShell on every tab tap.
    private var destination: RootDestination {
        if registration.isRegistrationDonePresented { return .registrationDone }
        switch router.screen {
        case .auth: return registration.hasSeenIntro ? .auth : .intro
        case .registration: return .registration
        case .home, .schedule, .clients, .notifications, .more: return .main
        }
    }
}

private enum RootDestination: Equatable {
    case intro
    case auth
    case registration
    case registrationDone
    case main
}

#Preview {
    RootView(preview: true)
}
