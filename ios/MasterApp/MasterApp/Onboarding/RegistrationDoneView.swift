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
                    RegistrationDoneIllustration(link: bookingLink.map(Self.displayLink))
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

    static func displayLink(_ url: URL) -> String {
        (url.host ?? "") + url.path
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

/// Ring of 12 segments that assembles, a check that pops in and draws,
/// and the master's booking link floating underneath. Loops every 6 s,
/// like the prototype's `obSeg` / `obPop` / `obCheck` keyframes.
struct RegistrationDoneIllustration: View {
    let link: String?
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let period = 6.0

    var body: some View {
        VStack(spacing: 22) {
            TimelineView(.animation(paused: reduceMotion)) { context in
                // Reduce Motion: hold the fully assembled frame.
                let elapsed = reduceMotion ? 3 : context.date.timeIntervalSince(start)
                ZStack {
                    ForEach(0..<12, id: \.self) { index in
                        let segment = Self.segment(elapsed - Double(index) * 0.07)
                        Self.arc(index)
                            .stroke(AppColor.brand, lineWidth: 30)
                            .frame(width: 260, height: 260)
                            .scaleEffect(segment.scale)
                            .opacity(segment.opacity)
                    }
                    ZStack {
                        Circle().fill(AppColor.ink)
                        CheckShape()
                            .trim(from: 0, to: Self.checkProgress(elapsed - 1.1))
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                            .frame(width: 44, height: 44)
                    }
                    .frame(width: 96, height: 96)
                    .scaleEffect(Self.popScale(elapsed - 0.9))
                }
                .frame(width: 260, height: 260)
            }
            if let link {
                OnboardingLinkPill(text: link)
                    .frame(maxWidth: 320)
                    .modifier(Floating(delay: 0))
            }
        }
        .frame(width: OnboardingCanvas.size.width, height: OnboardingCanvas.size.height)
        .background(OnboardingColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .accessibilityHidden(true)
    }

    /// Position inside the looping 6 s cycle, or nil before the first run starts.
    private static func phase(_ time: Double) -> Double? {
        time < 0 ? nil : time.truncatingRemainder(dividingBy: period) / period
    }

    private static func segment(_ time: Double) -> (opacity: Double, scale: CGFloat) {
        guard let p = phase(time) else { return (0, 1) }
        if p < 0.08 { let k = smooth(p / 0.08); return (k, 0.6 + 0.4 * k) }
        if p < 0.88 { return (1, 1) }
        return (1 - smooth((p - 0.88) / 0.12), 1)
    }

    private static func popScale(_ time: Double) -> CGFloat {
        guard let p = phase(time) else { return 0 }
        if p < 0.14 { let k = p / 0.14; return 1.08 * (1 - pow(1 - k, 3)) }
        if p < 0.20 { return 1.08 - 0.08 * smooth((p - 0.14) / 0.06) }
        if p < 0.88 { return 1 }
        return 1 - smooth((p - 0.88) / 0.12)
    }

    /// The prototype animates a 120-unit dash offset over a ~34-unit path,
    /// so the stroke only becomes visible late in each ramp.
    private static func checkProgress(_ time: Double) -> CGFloat {
        guard let p = phase(time) else { return 0 }
        let offset: Double
        if p < 0.22 { offset = 120 * (1 - smooth(p / 0.22)) }
        else if p < 0.88 { offset = 0 }
        else { offset = 120 * smooth((p - 0.88) / 0.12) }
        return min(max((120 - offset) / 34, 0), 1)
    }

    /// One 30° segment with a 2.4° gap on each side, starting at 12 o'clock.
    private static func arc(_ index: Int) -> Path {
        var path = Path()
        path.addArc(center: CGPoint(x: 130, y: 130), radius: 104,
                     startAngle: .degrees(Double(index) * 30 - 90 + 2.4),
                     endAngle: .degrees(Double(index + 1) * 30 - 90 - 2.4),
                     clockwise: false)
        return path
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
