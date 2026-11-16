import SwiftUI

/// Shown once at the end of master registration, between the last
/// Registration step and the tab shell. Every action leaves for the tab
/// shell except "Invite clients", which shares the booking link in place.
struct RegistrationDoneView: View {
    @EnvironmentObject private var registration: RegistrationFlow
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var bookingSettings: BookingSettingsStore
    @EnvironmentObject private var newAppointment: NewAppointmentStore

    private var bookingLink: URL? { bookingSettings.bookingPage?.enabled == true ? bookingSettings.bookingURL : nil }

    var body: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                ScaledCanvas(scale: OnboardingCanvas.scale(width: geometry.size.width - 32,
                                                           maxHeight: geometry.size.height - 360)) {
                    RegistrationDoneIllustration()
                }
                .padding(.top, 8)
                .frame(maxWidth: .infinity)

                VStack(spacing: 14) {
                    Text(Strings.Onboarding.doneTitle(name: profile.draft.firstName.trimmingCharacters(in: .whitespacesAndNewlines)))
                        .font(AppFont.screenTitle)
                        .tracking(-0.52)
                        .foregroundColor(AppColor.ink)
                    Text(Strings.Onboarding.doneBody)
                        .font(.system(size: 14.5))
                        .lineSpacing(4.5)
                        .foregroundColor(AppColor.textSecondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .padding(.top, 26)
                .padding(.horizontal, 24)

                Spacer(minLength: 0)

                VStack(spacing: 10) {
                    inviteButton
                    Button(Strings.Onboarding.doneAddAppointment) {
                        registration.leaveRegistrationDone(to: .home)
                        newAppointment.open()
                    }
                    .buttonStyle(DoneSecondaryButtonStyle())
                    Button(Strings.Onboarding.doneSchedule) { registration.leaveRegistrationDone(to: .schedule) }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(AppColor.brand)
                        .padding(.top, 8)
                        .frame(minHeight: 44)
                }
                .padding(.horizontal, 22)
                .padding(.bottom, 12)
            }
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .preferredColorScheme(.light)
    }

    @ViewBuilder private var inviteButton: some View {
        let label = HStack(spacing: 9) {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 15, weight: .semibold))
            Text(Strings.Onboarding.doneInvite)
        }
        if let bookingLink {
            ShareLink(item: bookingLink) { label }
                .buttonStyle(AppButtonStyle(variant: .brand))
        } else {
            // No published page yet (e.g. no services): booking is switched on in More.
            Button { registration.leaveRegistrationDone(to: .more) } label: { label }
                .buttonStyle(AppButtonStyle(variant: .brand))
        }
    }
}

/// White pill with brand-colored bold label ("Добавить запись").
private struct DoneSecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(AppFont.button)
            .foregroundColor(AppColor.brand)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(configuration.isPressed ? AppColor.brandTint : Color.white, in: Capsule())
            .contentShape(Capsule())
    }
}

/// The app-icon flower blooming one petal at a time, clockwise from the
/// top, then a green check that pops into its center and draws itself.
/// Plays once when the screen appears and holds the end state; afterwards
/// the flower sways gently.
struct RegistrationDoneIllustration: View {
    @State private var bloomed = false
    @State private var popped = false
    @State private var checked = false
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let flowerSize: CGFloat = 270
    /// The prototype's `cubic-bezier(.3, 1.4, .5, 1)`: a short overshoot.
    private static let pop = Animation.spring(response: 0.45, dampingFraction: 0.6)

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            // -3° to +3° and back every 6 s.
            let sway = reduceMotion ? 0 : -3 * cos(context.date.timeIntervalSince(start) / 6 * 2 * .pi)
            flower.rotationEffect(.degrees(sway))
        }
        .frame(width: OnboardingCanvas.size.width, height: OnboardingCanvas.size.height)
        .background(OnboardingColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .accessibilityHidden(true)
        .task { await play() }
    }

    private var flower: some View {
        ZStack {
            ForEach(OnboardingFlower.petalAngles.indices, id: \.self) { i in
                let angle = OnboardingFlower.petalAngles[i]
                FlowerPetal(dark: angle == 0 || angle == 180, size: Self.flowerSize)
                    .scaleEffect(bloomed ? 1 : 0)
                    .opacity(bloomed ? 1 : 0)
                    .animation(reduceMotion ? nil : Self.pop.delay(0.15 + Double(i) * 0.12), value: bloomed)
                    .rotationEffect(.degrees(angle))
            }
            ZStack {
                Circle()
                    .fill(AppColor.brand)
                    .shadow(color: AppColor.brand.opacity(0.35), radius: 12, y: 10)
                CheckShape()
                    .trim(from: 0, to: checked ? 1 : 0)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 5.5 * 34 / 44, lineCap: .round, lineJoin: .round))
                    .frame(width: 34, height: 34)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.45), value: checked)
            }
            .frame(width: 68, height: 68)
            .scaleEffect(popped ? 1 : 0)
            .animation(reduceMotion ? nil : Self.pop, value: popped)
        }
        .frame(width: Self.flowerSize, height: Self.flowerSize)
    }

    /// Petals from 0.15 s, the check circle at 1.0 s, the check stroke (with
    /// a success tap) at 1.2 s. Reduce Motion shows the end state at once.
    private func play() async {
        start = Date()
        if reduceMotion {
            bloomed = true; popped = true; checked = true
            return
        }
        bloomed = true
        try? await Task.sleep(nanoseconds: 1_000_000_000)
        popped = true
        try? await Task.sleep(nanoseconds: 200_000_000)
        checked = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

private struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 44
        var path = Path()
        path.move(to: CGPoint(x: 11 * s, y: 23 * s))
        path.addLine(to: CGPoint(x: 19 * s, y: 31 * s))
        path.addLine(to: CGPoint(x: 34 * s, y: 14 * s))
        return path
    }
}

#Preview {
    RegistrationDoneView().appEnvironment(AppDependencies())
}
