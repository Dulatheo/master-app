import SwiftUI

/// Launch animation from `Splash Loading.dc.html`: the 12 ring segments
/// fill around the clock while the scissors snip, looping every
/// `SplashMark.cycle` seconds. It stays up while `isLoading`, always runs
/// at least one full cycle, and when loading ends it finishes the current
/// cycle before calling `onFinished` -- so it never cuts off mid-loop.
struct SplashView: View {
    let isLoading: Bool
    let onFinished: () -> Void
    @State private var start = Date()
    @State private var isFinishing = false
    @State private var wordVisible = false

    var body: some View {
        VStack(spacing: 10) {
            SplashMark(start: start)
                .frame(width: 220, height: 220)
            Text(verbatim: "Tolyq")
                .font(.system(size: 30, weight: .bold))
                .tracking(-0.6)
                .foregroundColor(AppColor.ink)
                .opacity(wordVisible ? 1 : 0)
                .offset(y: wordVisible ? 0 : 8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(OnboardingColor.canvas.ignoresSafeArea())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("backend.loading"))
        .onAppear {
            // `spWord`: hidden for the first 10% of 1.2 s, in by 30%.
            withAnimation(.easeOut(duration: 0.24).delay(0.12)) { wordVisible = true }
            if !isLoading { finish() }
        }
        .onChange(of: isLoading) { loading in
            if !loading { finish() }
        }
    }

    private func finish() {
        guard !isFinishing else { return }
        isFinishing = true
        let elapsed = Date().timeIntervalSince(start)
        let cycles = max(1, (elapsed / SplashMark.cycle).rounded(.up))
        let remaining = cycles * SplashMark.cycle - elapsed
        DispatchQueue.main.asyncAfter(deadline: .now() + remaining) {
            // One light tap as the app appears.
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            onFinished()
        }
    }
}

/// The Tolyq mark (icon 2b), drawn in its 1024-unit design space and
/// animated from `start`.
struct SplashMark: View {
    static let cycle: Double = 2.4
    let start: Date

    private static let ink = AppColor.ink
    private static let track = Color(hex: 0xC9EBDC)

    var body: some View {
        TimelineView(.animation) { context in
            let t = context.date.timeIntervalSince(start)
            Canvas { gc, size in
                gc.scaleBy(x: size.width / 1024, y: size.height / 1024)
                for i in 0..<12 {
                    let arc = Self.segment(i)
                    gc.stroke(arc, with: .color(Self.track), lineWidth: 72)
                    let opacity = Self.fillOpacity(t - Double(i) * Self.cycle / 12 * 0.75)
                    if opacity > 0 {
                        gc.stroke(arc, with: .color(AppColor.brand.opacity(opacity)), lineWidth: 72)
                    }
                }
                // Scissors: drawn at half size around the center, pivot at (512, 510).
                var scissors = gc
                scissors.translateBy(x: 512, y: 512)
                scissors.scaleBy(x: 0.5, y: 0.5)
                scissors.translateBy(x: -512, y: -516)
                let snip = Self.snipAngle(t)
                Self.drawBlade(in: scissors, ring: CGPoint(x: 420, y: 700), blade: [CGPoint(x: 429, y: 613), CGPoint(x: 471, y: 637), CGPoint(x: 640, y: 272)], angle: -snip)
                Self.drawBlade(in: scissors, ring: CGPoint(x: 604, y: 700), blade: [CGPoint(x: 595, y: 613), CGPoint(x: 553, y: 637), CGPoint(x: 384, y: 272)], angle: snip)
                scissors.fill(Path(ellipseIn: CGRect(x: 512 - 20, y: 514 - 20, width: 40, height: 40)), with: .color(OnboardingColor.canvas))
            }
        }
        .accessibilityHidden(true)
    }

    /// `spFill`, linear: in over the first 3%, held until 78%, out by 90%.
    private static func fillOpacity(_ time: Double) -> Double {
        guard time >= 0 else { return 0 }
        let p = time.truncatingRemainder(dividingBy: cycle) / cycle
        if p < 0.03 { return p / 0.03 }
        if p < 0.78 { return 1 }
        if p < 0.90 { return 1 - (p - 0.78) / 0.12 }
        return 0
    }

    /// `spSnipA/B`: 0 → 11° → 0, ease-in-out, twice per cycle.
    private static func snipAngle(_ time: Double) -> Double {
        let half = cycle / 2
        let p = time.truncatingRemainder(dividingBy: half) / half
        let k = p < 0.5 ? p * 2 : (1 - p) * 2
        return 11 * smooth(k)
    }

    private static func segment(_ index: Int) -> Path {
        var path = Path()
        path.addArc(center: CGPoint(x: 512, y: 512), radius: 226,
                    startAngle: .degrees(Double(index) * 30 - 90 + 3),
                    endAngle: .degrees(Double(index + 1) * 30 - 90 - 3),
                    clockwise: false)
        return path
    }

    private static func drawBlade(in context: GraphicsContext, ring: CGPoint, blade: [CGPoint], angle: Double) {
        var gc = context
        gc.translateBy(x: 512, y: 510)
        gc.rotate(by: .degrees(angle))
        gc.translateBy(x: -512, y: -510)
        gc.stroke(Path(ellipseIn: CGRect(x: ring.x - 68, y: ring.y - 68, width: 136, height: 136)), with: .color(ink), lineWidth: 44)
        var polygon = Path()
        polygon.addLines(blade)
        polygon.closeSubpath()
        gc.fill(polygon, with: .color(ink))
        gc.stroke(polygon, with: .color(ink), style: StrokeStyle(lineWidth: 12, lineJoin: .round))
    }
}

#Preview {
    SplashView(isLoading: true) {}
}
