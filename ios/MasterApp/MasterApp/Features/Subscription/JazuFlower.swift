import SwiftUI

/// The Jazu flower: six petals around a green center. Animated, it turns slowly while each petal breathes
/// in turn (the paywall); still, it is the Premium mark on light cards.
struct JazuFlower: View {
    var size: CGFloat
    /// The paywall and the dark hero card: light ink petals on a dark background.
    var dark = true
    var animated = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let angles: [Double] = [0, 52, 128, 180, -128, -52]
    /// One petal in the design's 800×800 box centered on the flower.
    private static let petal: Path = {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: -78))
        path.addCurve(to: CGPoint(x: 0, y: -372), control1: CGPoint(x: 62, y: -150), control2: CGPoint(x: 78, y: -262))
        path.addCurve(to: CGPoint(x: 0, y: -78), control1: CGPoint(x: -78, y: -262), control2: CGPoint(x: -62, y: -150))
        path.closeSubpath()
        return path
    }()

    private var ink: Color { dark ? Color(hex: 0xEEF3F1) : AppColor.ink }
    private var green: Color { dark ? Color(hex: 0x19A678) : AppColor.brand }

    var body: some View {
        Group {
            if animated && !reduceMotion {
                TimelineView(.animation) { context in canvas(time: context.date.timeIntervalSinceReferenceDate) }
            } else {
                canvas(time: nil)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func canvas(time: TimeInterval?) -> some View {
        Canvas { context, canvasSize in
            let scale = canvasSize.width / 800
            context.translateBy(x: canvasSize.width / 2, y: canvasSize.height / 2)
            context.scaleBy(x: scale, y: scale)
            // A turn every 48 s.
            if let time { context.rotate(by: .degrees(time.truncatingRemainder(dividingBy: 48) / 48 * 360)) }
            for (index, angle) in Self.angles.enumerated() {
                var petal = context
                petal.rotate(by: .degrees(angle))
                if let time {
                    // Each petal swells to 109% and back every 3.6 s, 0.3 s after the one before.
                    let phase = (time - Double(index) * 0.3) / 3.6 * 2 * .pi
                    let grow = 1 + 0.045 * (1 - cos(phase))
                    petal.scaleBy(x: grow, y: grow)
                }
                petal.fill(Self.petal, with: .color(angle == 0 || angle == 180 ? ink : green))
            }
            context.fill(Path(ellipseIn: CGRect(x: -30, y: -30, width: 60, height: 60)), with: .color(green))
        }
    }
}
