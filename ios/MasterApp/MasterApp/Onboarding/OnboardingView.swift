import SwiftUI

/// Intro slides shown once after install, before phone entry. Advanced by
/// the primary button or a horizontal swipe; the illustration morphs
/// between slides while the copy fades up. "Get started" on the last
/// slide (or "Sign in" on the first) marks the intro as seen and hands
/// over to Auth.
struct OnboardingView: View {
    @EnvironmentObject private var registration: RegistrationFlow
    @State private var step = 0

    private static let slideCount = 3

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ScaledCanvas(scale: OnboardingCanvas.scale(width: geometry.size.width - 32,
                                                           maxHeight: geometry.size.height - 340)) {
                    OnboardingIllustration(step: step)
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity)

                VStack(alignment: .leading, spacing: 16) {
                    ProgressDots(total: Self.slideCount, currentIndex: step)
                    ZStack(alignment: .topLeading) {
                        slideCopy
                            .id(step)
                            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 10)), removal: .identity))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 26)
                .padding(.horizontal, 24)

                Spacer(minLength: 0)

                VStack(spacing: 16) {
                    PrimaryButton(title: step == Self.slideCount - 1 ? Strings.Onboarding.start : Strings.Onboarding.next) {
                        advance()
                    }
                    signInLink
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 22)
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 20)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height),
                          abs(value.translation.width) > 50 else { return }
                    if value.translation.width < 0 {
                        if step < Self.slideCount - 1 { go(to: step + 1) }
                    } else if step > 0 {
                        go(to: step - 1)
                    }
                }
        )
        .preferredColorScheme(.light)
    }

    private var slideCopy: some View {
        let copy: (String, String) = switch step {
        case 0: (Strings.Onboarding.slide1Title, Strings.Onboarding.slide1Body)
        case 1: (Strings.Onboarding.slide2Title, Strings.Onboarding.slide2Body)
        default: (Strings.Onboarding.slide3Title, Strings.Onboarding.slide3Body)
        }
        return VStack(alignment: .leading, spacing: 16) {
            Text(copy.0)
                .font(AppFont.screenTitle)
                .tracking(-0.52)
                .foregroundColor(AppColor.ink)
            Text(copy.1)
                .font(.system(size: 14.5))
                .lineSpacing(4.5)
                .foregroundColor(AppColor.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Only on the first slide; kept in layout so the button doesn't jump.
    private var signInLink: some View {
        HStack(spacing: 4) {
            Text(Strings.Onboarding.haveAccount)
                .foregroundColor(AppColor.textSecondary)
            Button(Strings.Onboarding.signIn) { registration.finishIntro() }
                .fontWeight(.semibold)
                .foregroundColor(AppColor.brand)
        }
        .font(.system(size: 13))
        .frame(height: 18)
        .opacity(step == 0 ? 1 : 0)
        .allowsHitTesting(step == 0)
        .accessibilityHidden(step != 0)
        .animation(.easeInOut(duration: 0.4), value: step)
    }

    private func advance() {
        if step < Self.slideCount - 1 { go(to: step + 1) } else { registration.finishIntro() }
    }

    private func go(to newStep: Int) {
        withAnimation(.easeOut(duration: 0.55)) { step = newStep }
    }
}

#Preview {
    OnboardingView().appEnvironment(AppDependencies())
}
