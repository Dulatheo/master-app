import SwiftUI

/// Registration is a single screen: an animated, button-driven pager
/// through 4 steps sharing one back button, one primary button, and one
/// set of progress dots -- rather than 4 separate screens each
/// duplicating that chrome.
///
/// Paging is deliberately NOT a `TabView(.page)` -- that gives free
/// swiping between steps with no public API to turn off. Instead each
/// step is shown via a plain `switch` on `registration.registrationStep`,
/// advanced only by the Back/Next buttons and animated with
/// `withAnimation` + `.transition`. Since a `switch` (unlike TabView,
/// which keeps every page alive) can tear down and rebuild a step's view
/// as you navigate away and back, all of the steps' form fields live in
/// `ProfileStore.draft` rather than local `@State` -- so nothing
/// typed is lost.
struct RegistrationView: View {
    @EnvironmentObject private var registration: RegistrationFlow
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var session: AuthSession
    @State private var isMovingForward = true
    @State private var showError = false

    var body: some View {
        NavigationStack {
            registrationContent
                .navigationTitle(stepTitle)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    if canGoBack {
                        ToolbarItem(placement: .navigationBarLeading) {
                            Button(action: goBack) {
                                Image(systemName: "chevron.left")
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .id(registration.registrationStep)
                            .accessibilityLabel(Strings.Registration.back)
                            .accessibilityIdentifier("registration-back")
                        }
                    }
                }
                .supportHelpButton()
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .disabled(session.isBusy)
        .alert(L("backend.errorTitle"), isPresented: $showError) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }

    private var registrationContent: some View {
        VStack(spacing: 0) {
            ZStack {
                switch registration.registrationStep {
                case .aboutYou:
                    AboutYouStepView()
                case .workplace:
                    WorkplaceStepView()
                case .myServices:
                    MyServicesStepView()
                case .workingHours:
                    WorkingHoursStepView()
                }
            }
            .id(registration.registrationStep)
            .transition(
                .asymmetric(
                    insertion: .move(edge: isMovingForward ? .trailing : .leading).combined(with: .opacity),
                    removal: .move(edge: isMovingForward ? .leading : .trailing).combined(with: .opacity)
                )
            )
            .frame(maxHeight: .infinity)
            .clipped()

            VStack(spacing: Spacing.base) {
                PrimaryButton(title: primaryButtonTitle, style: primaryButtonStyle) {
                    advance()
                }
                ProgressDots(total: RegistrationStep.allCases.count, currentIndex: registration.registrationStep.rawValue)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.base)
            .background(.bar)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
    }

    private var stepTitle: String {
        switch registration.registrationStep {
        case .aboutYou: return Strings.Registration.aboutYouTitle
        case .workplace: return L("places.title")
        case .myServices: return Strings.Registration.myServicesTitle
        case .workingHours: return Strings.Registration.workingHoursTitle
        }
    }

    private var canGoBack: Bool {
        registration.registrationStep != .aboutYou
    }

    private var primaryButtonTitle: String {
        if session.isBusy { return L("backend.wait") }
        return registration.registrationStep == .workingHours ? Strings.Registration.done : Strings.Registration.next
    }

    private var primaryButtonStyle: PrimaryButton.Style {
        if session.isBusy { return .disabled }
        if registration.registrationStep == .workplace && (profile.draft.workplaces ?? []).isEmpty { return .disabled }
        if registration.registrationStep == .workingHours && (profile.draft.workIntervals ?? []).isEmpty { return .disabled }
        if session.usesBackend && registration.registrationStep == .aboutYou && profile.draft.firstName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .disabled }
        return registration.registrationStep == .workingHours ? .dark : .brand
    }

    private func advance() {
        isMovingForward = true
        if let next = RegistrationStep(rawValue: registration.registrationStep.rawValue + 1) {
            withAnimation(.easeInOut(duration: 0.3)) {
                registration.registrationStep = next
            }
        } else {
            Task {
                if await profile.save(profile.draft) { registration.completeRegistration() }
                else { showError = true }
            }
        }
    }

    private func goBack() {
        guard canGoBack,
              let previous = RegistrationStep(rawValue: registration.registrationStep.rawValue - 1) else { return }
        isMovingForward = false
        registration.registrationStep = previous
    }
}

#Preview {
    RegistrationView().appEnvironment(AppDependencies())
}
