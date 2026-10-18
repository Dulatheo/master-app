import SwiftUI
import UIKit

/// Top banner confirming a successful change ("Услуга добавлена"), from the
/// prototype's `Toast` in `Beauty Master Prototype.dc.html`. It drops in with
/// a slight overshoot, the check pops and draws, it leaves after ~2.5 s or
/// when swiped up, and every show plays the system success haptic.
///
/// It lives in its own pass-through window so it stays visible above sheets
/// (e.g. My Services in More), which cover anything in the main window.
@MainActor
final class SuccessBanner: ObservableObject {
    static let shared = SuccessBanner()

    struct Item: Identifiable, Equatable {
        let id = UUID()
        let text: String
        /// Second line, e.g. "Дана · Стрижка · чт 16 окт, 10:00 – 11:30".
        var subtitle: String? = nil
        /// Dark toast (#14181c) used after creating from the timeline.
        var dark = false
        var action: (() -> Void)? = nil
        static func == (lhs: Item, rhs: Item) -> Bool { lhs.id == rhs.id }
    }

    @Published fileprivate(set) var current: Item?
    /// Where the banner is on screen; touches elsewhere go to the app.
    fileprivate var bannerFrame: CGRect = .zero
    private var window: UIWindow?

    static func show(_ text: String, subtitle: String? = nil, dark: Bool = false, action: (() -> Void)? = nil) { shared.show(text, subtitle: subtitle, dark: dark, action: action) }

    func show(_ text: String, subtitle: String? = nil, dark: Bool = false, action: (() -> Void)? = nil) {
        installWindowIfNeeded()
        // A new banner replaces the visible one (new id = fresh entrance).
        current = Item(text: text, subtitle: subtitle, dark: dark, action: action)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    fileprivate func finished(_ item: Item) {
        if current == item { current = nil; bannerFrame = .zero }
    }

    private func installWindowIfNeeded() {
        guard window == nil,
              let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive }) ?? UIApplication.shared.connectedScenes.first as? UIWindowScene
        else { return }
        let window = PassThroughWindow(windowScene: scene)
        window.isOverBanner = { [weak self] point in self?.bannerFrame.contains(point) ?? false }
        let host = UIHostingController(rootView: SuccessBannerHost(center: self))
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.windowLevel = .alert
        window.isHidden = false
        self.window = window
    }
}

/// Touches outside the banner reach the app underneath. SwiftUI hosts its
/// controls in the root view itself, so the banner's frame decides, not the hit view.
private final class PassThroughWindow: UIWindow {
    var isOverBanner: (CGPoint) -> Bool = { _ in false }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        isOverBanner(point) ? super.hitTest(point, with: event) : nil
    }
}

private struct SuccessBannerHost: View {
    @ObservedObject var center: SuccessBanner

    var body: some View {
        VStack {
            if let item = center.current {
                SuccessBannerView(item: item) { center.finished(item) }
                    .id(item.id)
                    .background(GeometryReader { geometry in
                        Color.clear
                            .onAppear { center.bannerFrame = geometry.frame(in: .global) }
                            .onChange(of: geometry.frame(in: .global)) { center.bannerFrame = $0 }
                    })
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 4)
        .preferredColorScheme(.light)
    }
}

private struct SuccessBannerView: View {
    let item: SuccessBanner.Item
    let onDone: () -> Void

    /// Shown for the prototype's 2000 ms plus its 450 ms entrance.
    private static let visibleFor: Double = 2.45
    private static let enter = Animation.timingCurve(0.2, 1.25, 0.35, 1, duration: 0.55)
    private static let exit = Animation.timingCurve(0.55, 0, 0.75, -0.25, duration: 0.55)

    @State private var isIn = false
    @State private var isLeaving = false
    @State private var dragOffset: CGFloat = 0
    @State private var isDragging = false
    @State private var height: CGFloat = 60
    @State private var iconScale: CGFloat = 0
    @State private var checkProgress: CGFloat = 0
    @State private var leaveTask: Task<Void, Never>?

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(AppColor.brand)
                CheckMark()
                    .trim(from: 0, to: checkProgress)
                    .stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                    .frame(width: 16, height: 16)
            }
            .frame(width: item.dark ? 26 : 30, height: item.dark ? 26 : 30)
            .scaleEffect(iconScale)

            VStack(alignment: .leading, spacing: 1) {
                Text(item.text)
                    .font(.system(size: 14, weight: .semibold))
                    .lineSpacing(2)
                    .foregroundColor(item.dark ? .white : AppColor.ink)
                    .lineLimit(2)
                if let subtitle = item.subtitle {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(item.dark ? Color(hex: 0xB9C2C9) : AppColor.textSecondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let action = item.action {
                Button(L("banner.view")) { action(); onDone() }
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(item.dark ? .white : AppColor.brand)
            }
        }
        .padding(.vertical, 12)
        .padding(.leading, item.dark ? 14 : 12)
        .padding(.trailing, item.dark ? 14 : 16)
        .background(item.dark ? AppColor.ink : Color.white, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(AppColor.ink.opacity(item.dark ? 0 : 0.04), lineWidth: 1))
        .shadow(color: AppColor.ink.opacity(0.16), radius: 18, y: 14)
        .background(GeometryReader { proxy in Color.clear.onAppear { height = proxy.size.height } })
        .offset(y: isIn && !isLeaving ? dragOffset : -(height + 64))
        .gesture(
            DragGesture(minimumDistance: 2)
                .onChanged { value in
                    guard !isLeaving else { return }
                    leaveTask?.cancel()
                    isDragging = true
                    let dy = value.translation.height
                    dragOffset = dy > 0 ? dy * 0.25 : dy
                }
                .onEnded { _ in
                    guard !isLeaving else { return }
                    isDragging = false
                    if dragOffset < -20 { leave() } else {
                        withAnimation(Self.enter) { dragOffset = 0 }
                        scheduleLeave(after: 1.2)
                    }
                }
        )
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(Self.enter) { isIn = true }
            withAnimation(.timingCurve(0.3, 1.5, 0.5, 1, duration: 0.35).delay(0.22)) { iconScale = 1 }
            withAnimation(.timingCurve(0.6, 0, 0.3, 1, duration: 0.42).delay(0.42)) { checkProgress = 1 }
            scheduleLeave(after: item.action != nil ? 7 : (item.dark ? 2.2 : Self.visibleFor))
        }
        .onDisappear { leaveTask?.cancel() }
    }

    private func scheduleLeave(after seconds: Double) {
        leaveTask?.cancel()
        leaveTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if !Task.isCancelled && !isDragging { leave() }
        }
    }

    private func leave() {
        guard !isLeaving else { return }
        leaveTask?.cancel()
        withAnimation(Self.exit) { isLeaving = true }
        Task {
            try? await Task.sleep(nanoseconds: 560_000_000)
            onDone()
        }
    }
}

/// The prototype's `M3.5 8.4l3 3 6-6.6` check in a 16-point box.
private struct CheckMark: Shape {
    func path(in rect: CGRect) -> Path {
        let s = rect.width / 16
        var path = Path()
        path.move(to: CGPoint(x: 3.5 * s, y: 8.4 * s))
        path.addLine(to: CGPoint(x: 6.5 * s, y: 11.4 * s))
        path.addLine(to: CGPoint(x: 12.5 * s, y: 4.8 * s))
        return path
    }
}

extension SuccessBanner {
    /// Picks the added / deleted / updated text by comparing item ids before
    /// and after a save (the saved lists change one item at a time).
    static func listChange<T: Identifiable>(from old: [T], to new: [T], added: String, updated: String, deleted: String) -> String {
        let before = Set(old.map(\.id)), after = Set(new.map(\.id))
        if !after.subtracting(before).isEmpty { return added }
        if !before.subtracting(after).isEmpty { return deleted }
        return updated
    }
}
