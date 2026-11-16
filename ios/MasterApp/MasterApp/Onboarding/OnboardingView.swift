import SwiftUI

/// Six intro slides shown once after install, before phone entry. Advanced
/// by the primary button or a horizontal swipe; the illustration morphs
/// between slides while the copy fades up. "Skip" on slides 2-5 jumps to
/// the last slide. "Get started" on the last slide (or "Sign in" on the
/// first) marks the intro as seen and hands over to Auth.
///
/// More → "App tour" shows the same slides again with `onClose` set: there
/// is no "Sign in", "Skip" works from the first slide, and "Done" on the
/// last slide calls `onClose` instead of touching the intro state.
struct OnboardingView: View {
    var onClose: (() -> Void)? = nil
    @EnvironmentObject private var registration: RegistrationFlow
    @State private var step = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let slideCount = 6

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
                    OnboardingDots(total: Self.slideCount, current: step)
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
                    PrimaryButton(title: step < Self.slideCount - 1 ? Strings.Onboarding.next : onClose == nil ? Strings.Onboarding.start : Strings.Registration.done) {
                        advance()
                    }
                    footer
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
        case 2: (Strings.Onboarding.slide3Title, Strings.Onboarding.slide3Body)
        case 3: (Strings.Onboarding.slide4Title, Strings.Onboarding.slide4Body)
        case 4: (Strings.Onboarding.slide5Title, Strings.Onboarding.slide5Body)
        default: (Strings.Onboarding.slide6Title, Strings.Onboarding.slide6Body)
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

    /// The line under the button: "Sign in" on the first slide, "Skip" on
    /// slides 2-5, nothing on the last. Always 18 pt tall so the button
    /// doesn't jump.
    private var footer: some View {
        let showsSignIn = step == 0 && onClose == nil
        let skippable = ((showsSignIn ? 1 : 0)...Self.slideCount - 2).contains(step)
        return ZStack {
            HStack(spacing: 4) {
                Text(Strings.Onboarding.haveAccount)
                    .foregroundColor(AppColor.textSecondary)
                Button(Strings.Onboarding.signIn) { registration.finishIntro() }
                    .fontWeight(.semibold)
                    .foregroundColor(AppColor.brand)
            }
            .opacity(showsSignIn ? 1 : 0)
            .allowsHitTesting(showsSignIn)
            .accessibilityHidden(!showsSignIn)

            Button(Strings.Onboarding.skip) { go(to: Self.slideCount - 1) }
                .fontWeight(.semibold)
                .foregroundColor(AppColor.textSecondary)
                .opacity(skippable ? 1 : 0)
                .allowsHitTesting(skippable)
                .accessibilityHidden(!skippable)
        }
        .font(.system(size: 13))
        .frame(height: 18)
        .animation(.easeInOut(duration: 0.4), value: step)
    }

    private func advance() {
        if step < Self.slideCount - 1 { go(to: step + 1) } else if let onClose { onClose() } else { registration.finishIntro() }
    }

    private func go(to newStep: Int) {
        // CSS `ease` for the copy; the scene sets its own curves.
        withAnimation(reduceMotion ? .easeInOut(duration: 0.3) : .timingCurve(0.25, 0.1, 0.25, 1, duration: 0.5)) { step = newStep }
    }
}

/// Slide indicator: the current slide is a long green pill, passed slides
/// light green dots, upcoming ones grey dots.
private struct OnboardingDots: View {
    let total: Int
    let current: Int

    private static let passed = Color(hex: 0x9FD8C3)

    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<total, id: \.self) { index in
                Capsule()
                    .fill(index == current ? AppColor.brand : index < current ? Self.passed : AppColor.dotInactive)
                    .frame(width: index == current ? 22 : 5, height: 5)
            }
        }
        .animation(.easeInOut(duration: 0.4), value: current)
        .accessibilityHidden(true)
    }
}

#Preview {
    OnboardingView().appEnvironment(AppDependencies())
}
