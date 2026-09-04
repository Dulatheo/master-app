import SwiftUI

/// Registration is a single screen: a swipeable, paginated stack of 5
/// steps sharing one back button, one primary button, and one set of
/// progress dots -- rather than 5 separate screens each duplicating that
/// chrome. `AppState.registrationStep` is the current page.
struct RegistrationView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        VStack(spacing: 0) {
            Button(Strings.Registration.back) {
                goBack()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(AppColor.textSecondary)
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)

            TabView(selection: $appState.registrationStep) {
                AboutYouStepView()
                    .tag(RegistrationStep.aboutYou)
                MyWorkStepView()
                    .tag(RegistrationStep.myWork)
                WorkplaceStepView()
                    .tag(RegistrationStep.workplace)
                MyServicesStepView()
                    .tag(RegistrationStep.myServices)
                WorkingHoursStepView()
                    .tag(RegistrationStep.workingHours)
            }
            .tabViewStyle(.page(indexDisplayMode: .never))

            VStack(spacing: Spacing.base) {
                PrimaryButton(title: primaryButtonTitle, style: primaryButtonStyle) {
                    advance()
                }
                ProgressDots(total: RegistrationStep.allCases.count, currentIndex: appState.registrationStep.rawValue)
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
    }

    private var primaryButtonTitle: String {
        appState.registrationStep == .workingHours ? Strings.Registration.done : Strings.Registration.next
    }

    private var primaryButtonStyle: PrimaryButton.Style {
        appState.registrationStep == .workingHours ? .dark : .brand
    }

    private func advance() {
        if let next = RegistrationStep(rawValue: appState.registrationStep.rawValue + 1) {
            appState.registrationStep = next
        } else {
            appState.go(to: .home)
        }
    }

    private func goBack() {
        if let previous = RegistrationStep(rawValue: appState.registrationStep.rawValue - 1) {
            appState.registrationStep = previous
        } else {
            appState.go(to: .verificationCode)
        }
    }
}

#Preview {
    RegistrationView().environmentObject(AppState())
}
