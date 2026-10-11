import SwiftUI

/// Colors used only by the onboarding illustrations (`Onboarding.dc.html`).
enum OnboardingColor {
    static let canvas = Color(hex: 0xE7F5EF)
    static let ring = Color(hex: 0xC9EBDC)
    static let lavender = Color(hex: 0xECE6FB)
    static let purple = Color(hex: 0x7B5BD6)
    static let amber = Color(hex: 0xF0B85A)
    static let liveDot = Color(hex: 0x2FD29C)
    static let avatar = Color(hex: 0xEEF6F3)
}

/// The illustration on intro slides 1-3. It is one canvas built from the
/// same pieces on every slide: changing `step` moves, rotates, scales and
/// fades each piece to its new spot instead of swapping the whole picture.
/// Drawn on the prototype's fixed 358x400 canvas; `ScaledCanvas` fits it
/// to the screen.
struct OnboardingIllustration: View {
    let step: Int

    var body: some View {
        ZStack(alignment: .topLeading) {
            place(.ring, delay: 0) { SpinningRing() }
            place(.qr, delay: 0.4) { qrCard }
            place(.day, delay: 0) { dayCard }
            place(.link, delay: 1.2) { OnboardingLinkPill(text: "tolyq.app/aigerim") }
            place(.free, delay: 2) { freePill }
            place(.toast, delay: 0.8) { toast }
            place(.client, delay: 1.6) { clientCard }
            place(.slots, delay: 2.4) { slots }
        }
        .frame(width: OnboardingCanvas.size.width, height: OnboardingCanvas.size.height, alignment: .topLeading)
        .background(OnboardingColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Placement

    private struct Pose {
        var x: CGFloat
        var y: CGFloat
        var rotation: Double = 0
        var scale: CGFloat = 1
        var opacity: Double = 1
    }

    private enum Piece {
        case ring, day, free, link, qr, toast, client, slots

        /// Pose on slides 1, 2 and 3.
        var poses: [Pose] {
            switch self {
            case .ring: return [Pose(x: 150, y: -90), Pose(x: -110, y: 150, scale: 1.15), Pose(x: 170, y: 170, scale: 0.9)]
            case .day: return [Pose(x: 61, y: 64, rotation: -3), Pose(x: 112, y: 150, rotation: 3, scale: 0.86), Pose(x: 4, y: 18, rotation: -3, scale: 0.8)]
            case .free: return [Pose(x: 168, y: 300), Pose(x: 200, y: 330, opacity: 0), Pose(x: 200, y: 330, opacity: 0)]
            case .link: return [Pose(x: 20, y: -40, opacity: 0), Pose(x: 20, y: 30), Pose(x: 20, y: -60, opacity: 0)]
            case .qr: return [Pose(x: -120, y: 120, rotation: -10, opacity: 0), Pose(x: 22, y: 92, rotation: -4), Pose(x: -120, y: 120, opacity: 0)]
            case .toast: return [Pose(x: 240, y: 70, scale: 0.7, opacity: 0), Pose(x: 196, y: 98), Pose(x: 240, y: 40, scale: 0.7, opacity: 0)]
            case .client: return [Pose(x: 110, y: 420, opacity: 0), Pose(x: 110, y: 420, opacity: 0), Pose(x: 96, y: 112, rotation: 2)]
            case .slots: return [Pose(x: 28, y: 420, opacity: 0), Pose(x: 28, y: 420, opacity: 0), Pose(x: 28, y: 302)]
            }
        }
    }

    private func place<V: View>(_ piece: Piece, delay: Double, @ViewBuilder _ content: () -> V) -> some View {
        let pose = piece.poses[step]
        return content()
            .fixedSize()
            .modifier(Floating(delay: delay))
            .scaleEffect(pose.scale)
            .rotationEffect(.degrees(pose.rotation))
            .offset(x: pose.x, y: pose.y)
            .animation(.timingCurve(0.65, 0, 0.25, 1, duration: 0.9), value: step)
            .opacity(pose.opacity)
            .animation(.easeInOut(duration: 0.55), value: step)
    }

    // MARK: - Pieces

    private var dayCard: some View {
        let isNew = step == 1
        return OnboardingCard(width: 236) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    label(Strings.Onboarding.illusToday, 13, .bold, AppColor.ink)
                    Spacer(minLength: 4)
                    label(step == 0 ? Strings.Onboarding.illusCount3 : Strings.Onboarding.illusCount4, 10.5, .semibold, AppColor.brand)
                }
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
                dayRow("10:00", "Дана С.", Strings.Onboarding.illusHaircut, AppColor.brand)
                dayRow("12:30", "Мария К.", Strings.Onboarding.illusColoring, OnboardingColor.purple)
                dayRow("15:00", "Алия Н.", Strings.Onboarding.illusStylingNew, AppColor.brand)
                    .background(isNew ? AppColor.brandTint : .clear, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .frame(height: step == 0 ? 0 : 42, alignment: .top)
                    .clipped()
                    .modifier(PulseRing(active: isNew, period: 1.8, cornerRadius: 12))
                    .opacity(step == 0 ? 0 : 1)
                    .animation(.easeInOut(duration: 0.7), value: step)
                dayRow("17:00", "Асель Т.", Strings.Onboarding.illusHairCare, OnboardingColor.amber)
            }
        }
    }

    private func dayRow(_ time: String, _ name: String, _ service: String, _ bar: Color) -> some View {
        HStack(spacing: 9) {
            label(time, 11, .bold, AppColor.ink)
                .frame(width: 34, alignment: .leading)
            RoundedRectangle(cornerRadius: 2)
                .fill(bar)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 1) {
                label(name, 11.5, .semibold, AppColor.ink)
                label(service, 10, .regular, AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 7)
        .padding(.horizontal, 8)
        .frame(height: 42)
    }

    private var freePill: some View {
        HStack(spacing: 7) {
            Circle().fill(OnboardingColor.purple).frame(width: 6, height: 6)
            Text(Strings.Onboarding.illusFree)
        }
        .font(.system(size: 11, weight: .bold))
        .foregroundColor(OnboardingColor.purple)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(OnboardingColor.lavender, in: Capsule())
        .shadow(color: OnboardingColor.purple.opacity(0.15), radius: 10, y: 8)
    }

    private static let qrCells: [Bool] = {
        var seed = 7
        return (0..<49).map { i in
            seed = (seed * 37 + 11) % 101
            let r = i / 7, c = i % 7
            let corner = (r < 2 && c < 2) || (r < 2 && c > 4) || (r > 4 && c < 2)
            return corner || seed % 3 == 0
        }
    }()

    private var qrCard: some View {
        let cell = (76 - 2 * 6) / 7.0
        return OnboardingCard(width: 104) {
            VStack(spacing: 2) {
                ForEach(0..<7, id: \.self) { r in
                    HStack(spacing: 2) {
                        ForEach(0..<7, id: \.self) { c in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(Self.qrCells[r * 7 + c] ? AppColor.ink : .clear)
                                .frame(width: cell, height: cell)
                        }
                    }
                }
            }
        }
    }

    private var toast: some View {
        HStack(spacing: 7) {
            Circle().fill(OnboardingColor.liveDot).frame(width: 7, height: 7)
            Text(Strings.Onboarding.illusNewBooking)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundColor(.white)
        .padding(.vertical, 8)
        .padding(.horizontal, 11)
        .background(AppColor.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var clientCard: some View {
        OnboardingCard(width: 236) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("ДС")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .frame(width: 38, height: 38)
                        .background(OnboardingColor.avatar, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        label("Дана Сейткали", 13, .bold, AppColor.ink)
                        label("+7 701 234 56 78", 10.5, .regular, AppColor.textSecondary)
                    }
                }
                Text(Strings.Onboarding.illusWishes.uppercased())
                    .font(.system(size: 9, weight: .bold))
                    .tracking(0.9)
                    .foregroundColor(AppColor.textMuted)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    chip(Strings.Onboarding.illusNoAmmonia)
                    chip(Strings.Onboarding.illusCoffee)
                    chip(Strings.Onboarding.illusEvery5Weeks)
                }
                .frame(width: 236 - 28, alignment: .leading)
            }
        }
    }

    private func chip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold))
            .foregroundColor(AppColor.ink)
            .lineLimit(1)
            .fixedSize()
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(AppColor.screenBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var slots: some View {
        HStack(spacing: 8) {
            label(Strings.Onboarding.illusPickTime, 11, .semibold, AppColor.textSecondary)
                .padding(.trailing, 2)
            slot("11:00", on: false)
            slot("14:30", on: true)
            slot("16:00", on: false)
        }
    }

    private func slot(_ time: String, on: Bool) -> some View {
        Text(time)
            .font(.system(size: 12, weight: .bold))
            .foregroundColor(on ? .white : AppColor.ink)
            .padding(.vertical, 9)
            .padding(.horizontal, 13)
            .background(on ? AppColor.brand : .white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .shadow(color: on ? AppColor.brand.opacity(0.3) : AppColor.ink.opacity(0.06), radius: on ? 10 : 8, y: on ? 8 : 6)
            .modifier(PulseRing(active: on, period: 2.2, cornerRadius: 12))
    }

    private func label(_ text: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// Fixed design-canvas size shared by both onboarding illustrations.
enum OnboardingCanvas {
    static let size = CGSize(width: 358, height: 400)

    /// Fits the canvas into `width`, never taller than `maxHeight`.
    static func scale(width: CGFloat, maxHeight: CGFloat) -> CGFloat {
        max(0.5, min(width / size.width, maxHeight / size.height))
    }
}

/// Lays out a fixed-size design canvas at `scale`, taking up only its scaled size.
struct ScaledCanvas<Content: View>: View {
    let scale: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: OnboardingCanvas.size.width * scale, height: OnboardingCanvas.size.height * scale, alignment: .topLeading)
    }
}

/// White floating card used inside the illustrations.
struct OnboardingCard<Content: View>: View {
    let width: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(14)
            .frame(width: width, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .shadow(color: AppColor.ink.opacity(0.09), radius: 17, y: 14)
    }
}

/// "↗ tolyq.app/…" booking-link pill.
struct OnboardingLinkPill: View {
    let text: String

    var body: some View {
        HStack(spacing: 8) {
            Text("↗")
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(AppColor.brand)
                .frame(width: 22, height: 22)
                .background(AppColor.brandTint, in: Circle())
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(AppColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .padding(.vertical, 9)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(Color.white, in: Capsule())
        .shadow(color: AppColor.ink.opacity(0.08), radius: 13, y: 10)
    }
}

/// Slowly rotating dashed ring behind the intro cards (60 s per turn).
private struct SpinningRing: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60) / 60
            Circle()
                .stroke(OnboardingColor.ring, style: StrokeStyle(lineWidth: 30, dash: [45.6, 6.8]))
                .frame(width: 200, height: 200)
                .rotationEffect(.degrees(reduceMotion ? 0 : turn * 360))
                .frame(width: 260, height: 260)
        }
    }
}

/// Gentle 6 px bob, 6 s per cycle, starting after `delay`.
struct Floating: ViewModifier {
    let delay: Double
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let elapsed = context.date.timeIntervalSince(start) - delay
            let lift = reduceMotion || elapsed <= 0 ? 0 : (1 - cos(elapsed / 6 * 2 * .pi)) / 2
            content.offset(y: -6 * lift)
        }
    }
}

/// Soft green halo that grows to 7 px and fades, like the prototype's
/// `obPulse` box-shadow.
struct PulseRing: ViewModifier {
    let active: Bool
    let period: Double
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.background {
            if active && !reduceMotion {
                TimelineView(.animation) { context in
                    let t = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                    let p = t < 0.5 ? smooth(t * 2) : 1 - smooth((t - 0.5) * 2)
                    RoundedRectangle(cornerRadius: cornerRadius + 7 * p, style: .continuous)
                        .fill(AppColor.brand.opacity(0.35 * (1 - p)))
                        .padding(-7 * p)
                }
            }
        }
    }
}

/// Ease-in-out on 0...1 (stands in for CSS `ease`/`ease-in-out` keyframes).
func smooth(_ t: Double) -> Double {
    let x = min(max(t, 0), 1)
    return x * x * (3 - 2 * x)
}

#Preview {
    VStack {
        OnboardingIllustration(step: 1)
    }
    .padding()
    .background(AppColor.screenBackground)
}
