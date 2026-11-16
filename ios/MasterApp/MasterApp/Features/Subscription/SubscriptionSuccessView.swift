import SwiftUI
import UIKit

/// "Subscription started": shown in place of the paywall right after a purchase, with one burst of confetti,
/// the flower popping in inside two rings, and the dates of the free month or the paid period.
struct SubscriptionSuccessView: View {
    let success: PremiumSuccess
    let opensReport: Bool
    let onDone: () -> Void
    let onShowSubscription: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var start = Date()

    private var until: String { SubscriptionFormat.date(success.until) }

    private var rows: [(String, String)] {
        success.trial
            ? [(Strings.Paywall.successToday, Strings.Paywall.successFree), (Strings.Subscription.rowFirstCharge, until), (Strings.Paywall.successThen, success.price)]
            : [(Strings.Subscription.rowPlan, success.period == .year ? Strings.Subscription.planYear : Strings.Subscription.planMonth),
               (Strings.Paywall.successPaid, success.price), (Strings.Subscription.rowNextCharge, until)]
    }

    var body: some View {
        ZStack {
            background
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    content.frame(maxWidth: .infinity).padding(.horizontal, 24).padding(.vertical, 12)
                }
                .scrollBounceBehavior(.basedOnSize)
                buttons.paywallEntrance(appeared, delay: 0.9)
            }
            if !reduceMotion { Confetti(start: start).ignoresSafeArea() }
        }
        .foregroundColor(PaywallColor.text)
        .onAppear {
            start = Date()
            appeared = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            UIAccessibility.post(notification: .announcement, argument: success.trial ? Strings.Paywall.successTitleTrial : Strings.Paywall.successTitlePaid)
        }
    }

    private var background: some View {
        TimelineView(.animation(minimumInterval: nil, paused: reduceMotion)) { context in
            let time = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
            GeometryReader { proxy in
                glow(size: 460, color: Color(hex: 0x19A678), opacity: 0.55, period: 7, shift: 0, time: time)
                    .position(x: -35 + 230, y: 40 + 230)
                glow(size: 440, color: AppColor.brand, opacity: 0.3, period: 8, shift: 5, time: time)
                    .position(x: -160 + 220, y: proxy.size.height + 220 - 220)
            }
        }
        .background(PaywallColor.background)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    private func glow(size: CGFloat, color: Color, opacity: Double, period: Double, shift: Double, time: TimeInterval) -> some View {
        let wave = (1 - cos((time + shift) / period * 2 * .pi)) / 2
        return Circle()
            .fill(RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: .center, startRadius: 0, endRadius: size * 0.34))
            .frame(width: size, height: size)
            .scaleEffect(1 + 0.14 * wave)
            .offset(x: 26 * wave, y: 18 * wave)
    }

    private var content: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            PoppingFlower(start: start, animated: !reduceMotion).frame(width: 150, height: 150)
            Text(success.trial ? Strings.Subscription.pillTrial : Strings.Paywall.successPillPaid)
                .font(.system(size: 12.5, weight: .bold)).foregroundColor(PaywallColor.mint)
                .padding(.horizontal, 13).padding(.vertical, 6)
                .background(Capsule().fill(PaywallColor.green.opacity(0.2)))
                .overlay(Capsule().strokeBorder(PaywallColor.mint.opacity(0.35), lineWidth: 1))
                .padding(.top, 6).paywallEntrance(appeared, delay: 0.35)
            Text(success.trial ? Strings.Paywall.successTitleTrial : Strings.Paywall.successTitlePaid)
                .font(.system(size: 28, weight: .bold)).tracking(-0.7).lineSpacing(1).multilineTextAlignment(.center)
                .padding(.top, 14).paywallEntrance(appeared, delay: 0.45)
                .accessibilityAddTraits(.isHeader)
            Text(success.trial ? Strings.Paywall.successTextTrial(until) : Strings.Paywall.successTextPaid)
                .font(.system(size: 15)).lineSpacing(3).foregroundColor(PaywallColor.text(0.7)).multilineTextAlignment(.center)
                .padding(.top, 8).paywallEntrance(appeared, delay: 0.55)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(row.0).foregroundColor(PaywallColor.text(0.6))
                        Spacer(minLength: 0)
                        Text(row.1).fontWeight(.semibold).multilineTextAlignment(.trailing)
                    }
                    .font(.system(size: 14))
                    .padding(.vertical, 12)
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(PaywallColor.white(0.06)))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(PaywallColor.white(0.12), lineWidth: 1))
            .padding(.top, 22).paywallEntrance(appeared, delay: 0.7)
            Text(success.trial ? Strings.Subscription.noteTrial(until) : Strings.Paywall.successNotePaid)
                .font(.system(size: 12.5)).lineSpacing(2).foregroundColor(PaywallColor.text(0.55)).multilineTextAlignment(.center)
                .padding(.top, 12).paywallEntrance(appeared, delay: 0.8)
            Spacer(minLength: 0)
        }
        .frame(minHeight: UIScreen.main.bounds.height * 0.72)
    }

    private var buttons: some View {
        VStack(spacing: 0) {
            Button(action: onDone) {
                Text(opensReport ? Strings.Paywall.successOpenReport : Strings.Paywall.successDone)
                    .font(.system(size: 16.5, weight: .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 17)
                    .background(Capsule().fill(LinearGradient(colors: [PaywallColor.ctaTop, PaywallColor.ctaBottom], startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("success-done")
            Button(action: onShowSubscription) {
                Text(Strings.Paywall.successShowSubscription).font(.system(size: 13.5, weight: .semibold)).frame(minHeight: 30)
            }
            .buttonStyle(.plain)
            .padding(.top, 7)
            .accessibilityIdentifier("success-subscription")
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }
}

/// The flower pops in (scale 0.2 → 1.12 → 1 with a small twist) while two rings spread out once.
private struct PoppingFlower: View {
    let start: Date
    let animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: nil, paused: !animated)) { context in
            let elapsed = animated ? context.date.timeIntervalSince(start) : 10
            ZStack {
                ring(elapsed - 0.35, opacity: 0.6)
                ring(elapsed - 0.75, opacity: 0.45)
                let pop = Self.pop(elapsed / 0.8)
                JazuFlower(size: 104, dark: true, animated: animated)
                    .scaleEffect(pop.scale)
                    .rotationEffect(.degrees(pop.rotation))
                    .opacity(pop.opacity)
            }
        }
        .accessibilityHidden(true)
    }

    private func ring(_ time: TimeInterval, opacity: Double) -> some View {
        let progress = min(max(time / 1.6, 0), 1)
        let eased = 1 - pow(1 - progress, 3)
        return Circle()
            .strokeBorder(PaywallColor.mint.opacity(opacity), lineWidth: 2)
            .padding(14)
            .scaleEffect(0.6 + 1.3 * eased)
            .opacity(time < 0 ? 0 : 0.7 * (1 - eased))
    }

    /// The design's keyframes over cubic-bezier(.2,.8,.2,1).
    static func pop(_ raw: Double) -> (scale: Double, rotation: Double, opacity: Double) {
        let t = Bezier(0.2, 0.8, 0.2, 1).value(min(max(raw, 0), 1))
        if t < 0.6 {
            let k = t / 0.6
            return (0.2 + (1.12 - 0.2) * k, -40 + 46 * k, k)
        }
        let k = (t - 0.6) / 0.4
        return (1.12 - 0.12 * k, 6 - 6 * k, 1)
    }
}

/// One burst of 70 pieces falling from above the top edge (the design's seeded layout).
private struct Confetti: View {
    let start: Date

    private struct Piece {
        var x: Double, width: Double, height: Double, round: Bool, color: Color
        var drift: Double, spin: Double, duration: Double, delay: Double
    }

    private static let colors: [Color] = [0x19A678, 0x5FE0B3, 0xEEF3F1, 0xF2C14E, 0x22C08C, 0xE58BB4].map { Color(hex: $0) }

    private static let pieces: [Piece] = {
        var seed = 7.0
        func random() -> Double { seed = (seed * 16807).truncatingRemainder(dividingBy: 2_147_483_647); return seed / 2_147_483_647 }
        return (0..<70).map { index in
            let width = 6 + (random() * 6).rounded()
            let round = random() < 0.25
            let strip = !round && random() < 0.4
            let x = random()
            let drift = ((random() - 0.5) * 160).rounded()
            let spin = ((random() - 0.5) * 1400).rounded()
            let duration = 2.3 + random() * 2
            let delay = random() * 1.5
            return Piece(x: x, width: strip ? 4 : width, height: round ? width : strip ? 14 : (width * 0.6).rounded(), round: round,
                         color: colors[index % colors.count], drift: drift, spin: spin, duration: duration, delay: delay)
        }
    }()

    private static let curve = Bezier(0.25, 0.5, 0.5, 1)
    private static let total = pieces.map { $0.delay + $0.duration }.max() ?? 0

    var body: some View {
        TimelineView(.animation) { context in
            let elapsed = context.date.timeIntervalSince(start)
            if elapsed < Self.total {
                Canvas { canvas, size in
                    for piece in Self.pieces {
                        let raw = (elapsed - piece.delay) / piece.duration
                        guard raw >= 0, raw < 1 else { continue }
                        let t = Self.curve.value(raw)
                        // Fully visible until 85% of the fall, then fading out.
                        let opacity = t < 0.85 ? 1 : max(0, 1 - (t - 0.85) / 0.15)
                        var piece2d = canvas
                        piece2d.opacity = opacity
                        piece2d.translateBy(x: piece.x * size.width + piece.drift * t, y: -40 + 940 * t)
                        piece2d.rotate(by: .degrees(piece.spin * t))
                        let rect = CGRect(x: 0, y: 0, width: piece.width, height: piece.height)
                        let shape = piece.round ? Path(ellipseIn: rect) : Path(roundedRect: rect, cornerRadius: 2)
                        piece2d.fill(shape, with: .color(piece.color))
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A CSS cubic-bezier timing curve.
private struct Bezier {
    let x1, y1, x2, y2: Double
    init(_ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) { (self.x1, self.y1, self.x2, self.y2) = (x1, y1, x2, y2) }

    private func sample(_ t: Double, _ a: Double, _ b: Double) -> Double {
        3 * a * t * (1 - t) * (1 - t) + 3 * b * t * t * (1 - t) + t * t * t
    }

    /// The curve's progress at time [x] (0...1), found by bisection on x(t).
    func value(_ x: Double) -> Double {
        var low = 0.0, high = 1.0, t = x
        for _ in 0..<24 {
            let current = sample(t, x1, x2)
            if abs(current - x) < 1e-5 { break }
            if current < x { low = t } else { high = t }
            t = (low + high) / 2
        }
        return sample(t, y1, y2)
    }
}
