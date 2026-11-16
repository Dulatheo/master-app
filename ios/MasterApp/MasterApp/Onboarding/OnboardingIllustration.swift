import SwiftUI

/// Colors used only by the onboarding illustrations (`Onboarding Jazu.dc.html`).
enum OnboardingColor {
    static let canvas = Color(hex: 0xE7F5EF)
    static let lavender = Color(hex: 0xECE6FB)
    static let purple = Color(hex: 0x7B5BD6)
    static let apptBar = Color(hex: 0x9B7BE0)
    static let liveDot = Color(hex: 0x2FD29C)
    static let whatsApp = Color(hex: 0x25D366)
    static let whatsAppText = Color(hex: 0x128C4A)
    static let readTicks = Color(hex: 0x34B7F1)
    static let blue = Color(hex: 0x4F8FE0)
    static let pink = Color(hex: 0xE58BB4)
    static let barIdle = Color(hex: 0xCFE9DE)
    static let lossTint = Color(hex: 0xFBEAE3)
    static let lossText = Color(hex: 0xB0532F)
    static let lapsedTint = Color(hex: 0xFCEFE0)
    static let lapsedText = Color(hex: 0xB86A1C)
    static let lapsedDot = Color(hex: 0xE08A2E)
    static let avatar = Color(hex: 0xEFE9FB)
    static let promoTint = Color(hex: 0xFFF1E6)
    static let promoText = Color(hex: 0xB4531A)
}

/// The scene on the six intro slides. It is one canvas built from the same
/// pieces on every slide: changing `step` moves, rotates, scales and fades
/// each piece to its own spot for that slide instead of swapping the
/// picture. Two pieces tie the slides together: the app-icon flower (one
/// petal per slide) and the 15:00 booking, which lands somewhere new on
/// every slide. Drawn on the prototype's fixed 358x400 canvas;
/// `ScaledCanvas` fits it to the screen.
struct OnboardingIllustration: View {
    let step: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            // With Reduce Motion the pieces jump to their new spots and the
            // whole scene cross-fades instead.
            if reduceMotion {
                scene.id(step).transition(.opacity)
            } else {
                scene
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.3) : nil, value: step)
        .frame(width: OnboardingCanvas.size.width, height: OnboardingCanvas.size.height, alignment: .topLeading)
        .background(OnboardingColor.canvas)
        .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var scene: some View {
        ZStack(alignment: .topLeading) {
            place(.flower, delay: 0) { OnboardingFlower(step: step, animated: !reduceMotion) }
            place(.day, delay: 0) { dayCard }
            place(.chart, delay: 0.3) { chartCard }
            place(.client, delay: 0.6) { clientCard }
            place(.bubble, delay: 0.4) { bubble }
            place(.promo, delay: 1) { promoCard }
            place(.slots, delay: 2.4) { slots }
            place(.link, delay: 1.2) { OnboardingLinkPill(text: Strings.Onboarding.illusBookingLink) }
            place(.auto, delay: 2) { pill(Strings.Onboarding.illusAutoSend, OnboardingColor.lavender, OnboardingColor.purple, dot: OnboardingColor.purple, shadow: OnboardingColor.purple.opacity(0.15)) }
            place(.free, delay: 2) { pill(Strings.Onboarding.illusFree, OnboardingColor.lavender, OnboardingColor.purple, dot: OnboardingColor.purple, shadow: OnboardingColor.purple.opacity(0.15)) }
            place(.loss, delay: 1.6) { pill(Strings.Onboarding.illusNoShows, OnboardingColor.lossTint, OnboardingColor.lossText, dot: OnboardingColor.lossText) }
            place(.lost, delay: 1.4) { pill(Strings.Onboarding.illusLapsed, OnboardingColor.lapsedTint, OnboardingColor.lapsedText, dot: OnboardingColor.lapsedDot) }
            place(.appt, delay: 0.2) { appointment }
            place(.toast, delay: 0.8) { toast }
            place(.plus, delay: 0.8) { pill("+ 12 000 ₸", AppColor.brand, .white, shadow: AppColor.brand.opacity(0.3)) }
            place(.disc, delay: 0.8) { discount }
        }
        .frame(width: OnboardingCanvas.size.width, height: OnboardingCanvas.size.height, alignment: .topLeading)
    }

    // MARK: - Placement

    private struct Pose {
        var x: CGFloat
        var y: CGFloat
        var rotation: Double = 0
        var scale: CGFloat = 1
        var opacity: Double = 1

        /// Same spot, hidden.
        var off: Pose { var pose = self; pose.opacity = 0; return pose }
    }

    private enum Piece {
        case flower, appt, toast, slots, link, bubble, auto, day, free, chart, plus, loss, client, lost, promo, disc

        /// Pose on slides 1-6: top-left corner in canvas points, then rotation
        /// and scale around the piece's center.
        var poses: [Pose] {
            switch self {
            case .flower: return [Pose(x: -34, y: -38, scale: 0.66), Pose(x: 222, y: -34, scale: 0.66), Pose(x: -40, y: 258, scale: 0.74), Pose(x: 226, y: 252, scale: 0.74), Pose(x: -34, y: -38, scale: 0.66), Pose(x: -16, y: 222)]
            case .appt: return [Pose(x: 66, y: 124, scale: 1.08), Pose(x: 26, y: 58, rotation: -3), Pose(x: 66, y: 178, scale: 0.92), Pose(x: 18, y: 34, rotation: -3, scale: 0.9), Pose(x: 66, y: 216, scale: 0.92), Pose(x: 24, y: 152, rotation: -2)]
            case .toast: return [Pose(x: 178, y: 88)] + Array(repeating: Pose(x: 230, y: 40, scale: 0.7).off, count: 5)
            case .slots: return [Pose(x: 64, y: 222)] + Array(repeating: Pose(x: 64, y: 430).off, count: 5)
            case .link: return [Pose(x: 76, y: 316)] + Array(repeating: Pose(x: 76, y: 430).off, count: 5)
            case .bubble: return [Pose(x: 110, y: 430).off, Pose(x: 104, y: 148, rotation: 2)] + Array(repeating: Pose(x: 380, y: 148).off, count: 4)
            case .auto: return [Pose(x: 40, y: 430).off, Pose(x: 34, y: 326)] + Array(repeating: Pose(x: 34, y: 430).off, count: 4)
            case .day: return [Pose(x: 61, y: 430).off, Pose(x: 61, y: 430).off, Pose(x: 61, y: 46)] + Array(repeating: Pose(x: -260, y: 46).off, count: 3)
            case .free: return [Pose(x: 170, y: 430).off, Pose(x: 170, y: 430).off, Pose(x: 166, y: 326)] + Array(repeating: Pose(x: 166, y: 430).off, count: 3)
            case .chart: return Array(repeating: Pose(x: 51, y: 430).off, count: 3) + [Pose(x: 51, y: 104), Pose(x: 380, y: 104).off, Pose(x: 380, y: 104).off]
            case .plus:
                let hidden = Pose(x: 236, y: 60, scale: 0.6).off
                return [hidden, hidden, hidden, Pose(x: 232, y: 44), hidden, hidden]
            case .loss: return Array(repeating: Pose(x: 22, y: 430).off, count: 3) + [Pose(x: 22, y: 336), Pose(x: 22, y: 430).off, Pose(x: 22, y: 430).off]
            case .client: return Array(repeating: Pose(x: 61, y: 430).off, count: 4) + [Pose(x: 61, y: 62), Pose(x: 92, y: -8, rotation: 3, scale: 0.8)]
            case .lost: return Array(repeating: Pose(x: 150, y: 430).off, count: 4) + [Pose(x: 138, y: 340), Pose(x: 138, y: 430).off]
            case .promo: return Array(repeating: Pose(x: 380, y: 236).off, count: 5) + [Pose(x: 112, y: 240, rotation: 3)]
            case .disc: return Array(repeating: Pose(x: 214, y: 150, scale: 0.4).off, count: 5) + [Pose(x: 196, y: 136, rotation: 6)]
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
            .animation(reduceMotion ? nil : .timingCurve(0.65, 0, 0.25, 1, duration: 0.9), value: step)
            .opacity(pose.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.55), value: step)
    }

    // MARK: - Pieces

    /// The 15:00 booking that travels through all six slides. On slides 3 and
    /// 5 it sits inside a card, so it turns flat and tinted there.
    private var appointment: some View {
        let inset = step == 2 || step == 4
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                label("15:00", 12.5, .bold, AppColor.ink)
                label("17:00", 10, .regular, AppColor.textMuted)
            }
            .frame(width: 38, alignment: .leading)
            RoundedRectangle(cornerRadius: 2)
                .fill(OnboardingColor.apptBar)
                .frame(width: 3, height: 30)
            VStack(alignment: .leading, spacing: 0) {
                label(Strings.Onboarding.illusColoring, 12.5, .semibold, AppColor.ink)
                label("Алина Досова", 10.5, .regular, AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 12)
        .frame(width: 226)
        .background(inset ? AppColor.brandTint : .white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: AppColor.ink.opacity(inset ? 0 : 0.12), radius: 17, y: 14)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: step)
        .modifier(PulseRing(active: step == 0 || step == 2, period: 1.8, cornerRadius: 16))
    }

    private var toast: some View {
        HStack(spacing: 7) {
            Circle().fill(OnboardingColor.liveDot).frame(width: 7, height: 7)
            Text(Strings.Onboarding.illusBookingCreated)
        }
        .font(.system(size: 10.5, weight: .semibold))
        .foregroundColor(.white)
        .padding(.vertical, 8)
        .padding(.horizontal, 11)
        .background(AppColor.ink, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var slots: some View {
        HStack(spacing: 8) {
            slot("12:30", on: false)
            slot("14:00", on: false)
            slot("15:00", on: true)
            slot("17:30", on: false)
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
    }

    /// WhatsApp reminder about the booking.
    private var bubble: some View {
        let reminder = Strings.Onboarding.illusReminder
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text("✆")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 18, height: 18)
                    .background(OnboardingColor.whatsApp, in: Circle())
                label("WhatsApp", 11.5, .bold, OnboardingColor.whatsAppText)
            }
            .padding(.bottom, 6)
            (Text(reminder.before) + Text("15:00").bold() + Text(reminder.after))
                .font(.system(size: 12))
                .lineSpacing(2.5)
                .foregroundColor(AppColor.ink)
                .fixedSize(horizontal: false, vertical: true)
            (Text("13:00 ") + Text("✓✓").foregroundColor(OnboardingColor.readTicks))
                .font(.system(size: 10))
                .foregroundColor(AppColor.textMuted)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.top, 3)
        }
        .padding(.top, 11)
        .padding(.horizontal, 13)
        .padding(.bottom, 9)
        .frame(width: 226, alignment: .leading)
        .background {
            // Chat bubble: every corner rounded except the sharper top-left one.
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white)
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(.white).frame(width: 40, height: 40)
            }
            .compositingGroup()
            .shadow(color: AppColor.ink.opacity(0.12), radius: 17, y: 14)
        }
    }

    private var dayCard: some View {
        OnboardingCard(width: 236) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    label(Strings.Onboarding.illusDayTitle, 13, .bold, AppColor.ink)
                    Spacer(minLength: 4)
                    label(Strings.Onboarding.illusDayCount, 10.5, .semibold, AppColor.brand)
                }
                .frame(height: 17)
                .padding(.horizontal, 4)
                .padding(.bottom, 6)
                dayRow("10:00", Strings.Onboarding.illusHaircut, "Дана Жумабаева", OnboardingColor.blue)
                dayRow("11:30", Strings.Onboarding.illusStyling, "Мадина Сейткали", OnboardingColor.pink)
                // The traveling booking lands in this gap on slide 3.
                Color.clear.frame(height: 50)
                dayRow("17:30", Strings.Onboarding.illusHaircutStyling, "Жанна Ким", OnboardingColor.blue)
            }
        }
    }

    private func dayRow(_ time: String, _ title: String, _ subtitle: String, _ bar: Color) -> some View {
        HStack(spacing: 9) {
            label(time, 11, .bold, AppColor.ink)
                .frame(width: 34, alignment: .leading)
            RoundedRectangle(cornerRadius: 2)
                .fill(bar)
                .frame(width: 3, height: 26)
            VStack(alignment: .leading, spacing: 0) {
                label(title, 11.5, .semibold, AppColor.ink)
                label(subtitle, 10, .regular, AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        // The prototype's row height, so the booking fits the gap on slide 3.
        .frame(height: 42)
    }

    private static let barHeights: [CGFloat] = [38, 32, 44, 54, 62, 78]

    private var chartCard: some View {
        let months = Strings.Onboarding.illusMonths
        return OnboardingCard(width: 256) {
            VStack(alignment: .leading, spacing: 0) {
                caption(Strings.Onboarding.illusProfit)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    label("579 900 ₸", 24, .bold, AppColor.ink)
                        .tracking(-0.48)
                    label("▲ 17%", 9.5, .bold, AppColor.brandTintText)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 7)
                        .background(AppColor.brandTint, in: Capsule())
                }
                .padding(.top, 3)
                .padding(.bottom, 12)
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(Self.barHeights.indices, id: \.self) { i in
                        let isLast = i == Self.barHeights.count - 1
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(isLast ? AppColor.brand : OnboardingColor.barIdle)
                                .frame(height: step == 3 ? Self.barHeights[i] : 6)
                                // Grows with a slight overshoot, one bar after another.
                                .animation(reduceMotion ? nil : .timingCurve(0.3, 1.3, 0.5, 1, duration: 0.8).delay(0.25 + Double(i) * 0.07), value: step)
                            label(i < months.count ? months[i] : "", 9.5, isLast ? .bold : .medium, isLast ? AppColor.ink : AppColor.textMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 100, alignment: .bottom)
            }
        }
    }

    private var clientCard: some View {
        OnboardingCard(width: 236) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    Text("АД")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(OnboardingColor.purple)
                        .frame(width: 38, height: 38)
                        .background(OnboardingColor.avatar, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    VStack(alignment: .leading, spacing: 0) {
                        label("Алина Досова", 13, .bold, AppColor.ink)
                        label(Strings.Onboarding.illusClientStats, 10.5, .regular, AppColor.textSecondary)
                    }
                }
                caption(Strings.Onboarding.illusNotes)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                FlowLayout(spacing: 5, lineSpacing: 5) {
                    chip(Strings.Onboarding.illusCoolShades)
                    chip(Strings.Onboarding.illusEvery5Weeks)
                }
                .frame(width: 236 - 28, alignment: .leading)
                caption(Strings.Onboarding.illusVisitHistory)
                    .padding(.top, 12)
                    .padding(.bottom, 6)
                // The traveling booking lands here on slide 5.
                Color.clear.frame(height: 46)
            }
        }
    }

    private func chip(_ text: String) -> some View {
        label(text, 10, .semibold, AppColor.ink)
            .padding(.vertical, 4)
            .padding(.horizontal, 8)
            .background(AppColor.screenBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private var promoCard: some View {
        HStack(spacing: 11) {
            Text("−15%")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(OnboardingColor.promoText)
                .frame(width: 56, height: 48)
                .background(OnboardingColor.promoTint, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 0) {
                label(Strings.Onboarding.illusPromoTitle, 12.5, .bold, AppColor.ink)
                label(Strings.Onboarding.illusPromoBody, 10.5, .regular, AppColor.textSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(width: 216, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .shadow(color: AppColor.ink.opacity(0.09), radius: 17, y: 14)
    }

    private var discount: some View {
        label(Strings.Onboarding.illusLoyalDiscount, 12, .bold, OnboardingColor.promoText)
            .padding(.vertical, 6)
            .padding(.horizontal, 11)
            .background(OnboardingColor.promoTint, in: Capsule())
            .shadow(color: OnboardingColor.promoText.opacity(0.2), radius: 10, y: 8)
    }

    private func pill(_ text: String, _ background: Color, _ foreground: Color, dot: Color? = nil, shadow: Color = .clear) -> some View {
        HStack(spacing: 7) {
            if let dot { Circle().fill(dot).frame(width: 6, height: 6) }
            Text(text).lineLimit(1)
        }
        .font(.system(size: 11, weight: .bold))
        .foregroundColor(foreground)
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .background(background, in: Capsule())
        .shadow(color: shadow, radius: 10, y: 8)
    }

    private func caption(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .tracking(0.9)
            .foregroundColor(AppColor.textMuted)
            .lineLimit(1)
            .fixedSize()
    }

    private func label(_ text: String, _ size: CGFloat, _ weight: Font.Weight, _ color: Color) -> some View {
        Text(text)
            .font(.system(size: size, weight: weight))
            .foregroundColor(color)
            .lineLimit(1)
            .fixedSize()
    }
}

/// The app-icon flower: six petals for six slides. Petals up to the current
/// slide are solid, the rest faint, and the flower turns so the current
/// slide's petal points up (always turning the same way going forward).
struct OnboardingFlower: View {
    let step: Int
    var animated = true

    static let size: CGFloat = 170
    /// Petal directions, clockwise from the top.
    static let petalAngles: [Double] = [0, 52, 128, 180, -128, -52]
    private static let turns: [Double] = [0, -52, -128, -180, -232, -308]
    /// Points per unit of the prototype's 800-unit SVG viewBox.
    private static let unit = size / 800

    var body: some View {
        ZStack {
            ForEach(Self.petalAngles.indices, id: \.self) { i in
                FlowerPetal(dark: Self.petalAngles[i] == 0 || Self.petalAngles[i] == 180, size: Self.size)
                    .rotationEffect(.degrees(Self.petalAngles[i]))
                    .compositingGroup()
                    .opacity(i <= step ? 1 : 0.16)
                    .animation(animated ? .easeInOut(duration: 0.7).delay(i == step ? 0.25 : 0) : nil, value: step)
            }
            Circle()
                .fill(AppColor.brand)
                .frame(width: 60 * Self.unit, height: 60 * Self.unit)
        }
        .frame(width: Self.size, height: Self.size)
        .rotationEffect(.degrees(Self.turns[min(max(step, 0), Self.turns.count - 1)]))
        .animation(animated ? .timingCurve(0.65, 0, 0.25, 1, duration: 1) : nil, value: step)
    }

    /// Maps a point of the 800-unit viewBox (origin at the center) into `rect`.
    fileprivate static func point(_ x: CGFloat, _ y: CGFloat, in rect: CGRect) -> CGPoint {
        let k = rect.width / 800
        return CGPoint(x: rect.midX + x * k, y: rect.midY + y * k)
    }
}

/// One petal of the app-icon flower, pointing up, drawn in a `size` square
/// whose center is the flower's center. Rotate it to place it.
struct FlowerPetal: View {
    let dark: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            PetalShape().fill(dark ? AppColor.ink : AppColor.brand)
            PetalSlot().stroke(OnboardingColor.canvas, style: StrokeStyle(lineWidth: 9 * size / 800, lineCap: .round))
            PetalSlotDot().fill(OnboardingColor.canvas)
        }
        .frame(width: size, height: size)
    }
}

/// `M0 -78 C62 -150 78 -262 0 -372 C-78 -262 -62 -150 0 -78Z`
private struct PetalShape: Shape {
    func path(in rect: CGRect) -> Path {
        let p = { (x: CGFloat, y: CGFloat) in OnboardingFlower.point(x, y, in: rect) }
        var path = Path()
        path.move(to: p(0, -78))
        path.addCurve(to: p(0, -372), control1: p(62, -150), control2: p(78, -262))
        path.addCurve(to: p(0, -78), control1: p(-78, -262), control2: p(-62, -150))
        path.closeSubpath()
        return path
    }
}

/// The slot line cut into each petal.
private struct PetalSlot: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: OnboardingFlower.point(0, -150, in: rect))
        path.addLine(to: OnboardingFlower.point(0, -250, in: rect))
        return path
    }
}

/// The round end of the petal slot.
private struct PetalSlotDot: Shape {
    func path(in rect: CGRect) -> Path {
        let center = OnboardingFlower.point(0, -146, in: rect)
        let r = 13 * rect.width / 800
        return Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r))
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

/// "↗ …" booking-link pill.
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
        OnboardingIllustration(step: 3)
    }
    .padding()
    .background(AppColor.screenBackground)
}
