import SwiftUI

/// The paywall's dark palette (design: Jazu Premium paywall).
enum PaywallColor {
    static let background = Color(hex: 0x0C1210)
    static let text = Color(hex: 0xEEF3F1)
    static let green = Color(hex: 0x19A678)
    static let mint = Color(hex: 0x5FE0B3)
    static let ctaTop = Color(hex: 0x22C08C)
    static let ctaBottom = AppColor.brand
    static func text(_ opacity: Double) -> Color { text.opacity(opacity) }
    static func white(_ opacity: Double) -> Color { Color.white.opacity(opacity) }
}

/// Jazu Premium paywall: the features, both plans with store prices, purchase and restore.
/// Presented full screen; closing returns wherever it was opened from.
struct PaywallView: View {
    @StateObject private var viewModel: PaywallViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false
    @State private var legalPage: SiteLink?
    @State private var success: PremiumSuccess?
    private let opensReport: Bool
    private let onShowSubscription: (() -> Void)?

    /// [opensReport]: opened from the locked report, so the success screen leads back to it.
    /// [onShowSubscription]: opens the Subscription screen after this one closes; nil when it is already under it.
    init(store: SubscriptionStore, selected: PremiumPeriod = .year, opensReport: Bool = false, onShowSubscription: (() -> Void)? = nil) {
        _viewModel = StateObject(wrappedValue: PaywallViewModel(store: store, selected: selected))
        self.opensReport = opensReport
        self.onShowSubscription = onShowSubscription
    }

    var body: some View {
        ZStack {
            if let success {
                SubscriptionSuccessView(success: success, opensReport: opensReport,
                                        onDone: { dismiss() },
                                        onShowSubscription: { dismiss(); onShowSubscription?() })
                    .transition(.opacity)
            } else {
                paywall.transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
    }

    private var paywall: some View {
        ZStack(alignment: .topTrailing) {
            background
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) { header }
                bottomPanel
            }
            closeButton
        }
        .foregroundColor(PaywallColor.text)
        .task { await viewModel.load() }
        .onAppear { appeared = true }
        .environment(\.openURL, OpenURLAction { url in legalPage = SiteLink(url: url); return .handled })
        .fullScreenCover(item: $legalPage) { page in SafariView(url: page.url).ignoresSafeArea() }
        .alert(viewModel.errorMessage ?? "", isPresented: Binding(get: { viewModel.errorMessage != nil }, set: { if !$0 { viewModel.errorMessage = nil } })) {
            Button(Strings.Common.ok, role: .cancel) {}
        }
    }

    private func finish(_ outcome: PaywallViewModel.Outcome?) {
        switch outcome {
        case .purchased(let result): withAnimation(.easeOut(duration: 0.3)) { success = result }
        case .done(let text): dismiss(); SuccessBanner.show(text)
        case .notice(let text): SuccessBanner.show(text, dark: true)
        case nil: break
        }
    }

    // MARK: Background

    private var background: some View {
        ZStack {
            PaywallColor.background
            if reduceMotion {
                glows(time: 0)
            } else {
                TimelineView(.animation) { context in glows(time: context.date.timeIntervalSinceReferenceDate) }
            }
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }

    /// Three soft green lights that drift and swell (7, 9 and 8 s loops).
    private func glows(time: TimeInterval) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                glow(size: 460, color: Color(hex: 0x19A678), opacity: 0.55, period: 7, shift: 0, time: time)
                    .position(x: -120 + 230, y: -140 + 230)
                glow(size: 420, color: Color(hex: 0x22C08C), opacity: 0.22, period: 9, shift: 3, time: time)
                    .position(x: proxy.size.width + 180 - 210, y: 260 + 210)
                glow(size: 440, color: AppColor.brand, opacity: 0.3, period: 8, shift: 5, time: time)
                    .position(x: -160 + 220, y: proxy.size.height + 200 - 220)
            }
        }
    }

    private func glow(size: CGFloat, color: Color, opacity: Double, period: Double, shift: Double, time: TimeInterval) -> some View {
        let wave = (1 - cos((time + shift) / period * 2 * .pi)) / 2
        return Circle()
            .fill(RadialGradient(colors: [color.opacity(opacity), color.opacity(0)], center: .center, startRadius: 0, endRadius: size * 0.34))
            .frame(width: size, height: size)
            .scaleEffect(1 + 0.14 * wave)
            .offset(x: 26 * wave, y: 18 * wave)
            .opacity(0.85 + 0.15 * wave)
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundColor(PaywallColor.text(0.8))
                .frame(width: 34, height: 34).background(Circle().fill(PaywallColor.white(0.1)))
        }
        .buttonStyle(.plain)
        .disabled(viewModel.busy != nil)
        .padding(.trailing, 16)
        .padding(.top, 6)
        .accessibilityLabel(Strings.Paywall.close)
        .accessibilityIdentifier("paywall-close")
    }

    // MARK: Header and features

    private var header: some View {
        VStack(spacing: 0) {
            JazuFlower(size: 112, dark: true, animated: true).paywallEntrance(appeared, delay: 0)
            Text(verbatim: "Jazu Premium").font(.system(size: 29, weight: .bold)).tracking(-0.7).padding(.top, 2)
                .paywallEntrance(appeared, delay: 0.08)
            Text(viewModel.lead).font(.system(size: 14.5)).foregroundColor(PaywallColor.text(0.68)).multilineTextAlignment(.center)
                .padding(.top, 4).paywallEntrance(appeared, delay: 0.14)
            if viewModel.offersTrial {
                Text(Strings.Paywall.trialBadge).font(.system(size: 12.5, weight: .bold)).foregroundColor(PaywallColor.mint)
                    .padding(.horizontal, 13).padding(.vertical, 6)
                    .background(Capsule().fill(PaywallColor.green.opacity(0.2)))
                    .overlay(Capsule().strokeBorder(PaywallColor.mint.opacity(0.35), lineWidth: 1))
                    .padding(.top, 10).paywallEntrance(appeared, delay: 0.2)
            }
            VStack(spacing: 0) {
                ForEach(Array(PremiumFeature.allCases.enumerated()), id: \.element) { index, feature in
                    featureRow(feature).paywallEntrance(appeared, delay: 0.25 + Double(index) * 0.07, duration: 0.5)
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 20)
        .padding(.top, 2)
        .padding(.bottom, 10)
    }

    private func featureRow(_ feature: PremiumFeature) -> some View {
        let open = viewModel.openFeature == feature
        return Button { withAnimation(.easeOut(duration: 0.2)) { viewModel.toggle(feature) } } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 11) {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                        .frame(width: 22, height: 22).background(Circle().fill(PaywallColor.green))
                    Text(feature.title).font(.system(size: 14.5, weight: .medium)).multilineTextAlignment(.leading)
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(PaywallColor.text(0.35))
                        .rotationEffect(.degrees(open ? 90 : 0))
                }
                if open {
                    Text(feature.detail).font(.system(size: 13)).lineSpacing(2).foregroundColor(PaywallColor.text(0.62))
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .padding(.leading, 33).padding(.bottom, 2)
                        .transition(.opacity.combined(with: .offset(y: 6)))
                }
            }
            .padding(.vertical, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint(open ? "" : feature.detail)
    }

    // MARK: Plans and purchase

    private var bottomPanel: some View {
        VStack(spacing: 0) {
            plans.frame(height: 112)
            Text(viewModel.terms).font(.system(size: 12.5)).foregroundColor(PaywallColor.text(0.65)).multilineTextAlignment(.center)
                .frame(minHeight: 16).padding(.top, 10).padding(.bottom, 9)
            ctaButton
            Text(Strings.Paywall.cancelAnytime).font(.system(size: 12)).foregroundColor(PaywallColor.text(0.5)).padding(.top, 8)
            Button { Task { finish(await viewModel.restore()) } } label: {
                HStack(spacing: 7) {
                    if viewModel.busy == .restoring { ProgressView().tint(.white).scaleEffect(0.7).frame(width: 13, height: 13) }
                    Text(viewModel.busy == .restoring ? Strings.Paywall.restoring : Strings.Paywall.restore)
                        .font(.system(size: 13.5, weight: .semibold))
                }
                .frame(minHeight: 30)
            }
            .buttonStyle(.plain)
            .disabled(viewModel.busy != nil)
            .padding(.top, 4)
            .accessibilityIdentifier("paywall-restore")
            Text(AppInfo.legalNotice(Strings.Paywall.legal, language: SupportViewModel.appLanguage))
                .font(.system(size: 12)).foregroundColor(PaywallColor.text(0.5)).tint(PaywallColor.text(0.5))
                .underline().multilineTextAlignment(.center).padding(.top, 3)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(
            LinearGradient(stops: [.init(color: PaywallColor.background.opacity(0), location: 0), .init(color: PaywallColor.background, location: 0.12)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom))
    }

    @ViewBuilder private var plans: some View {
        switch viewModel.phase {
        case .loading:
            HStack(spacing: 10) {
                ShimmerBlock(cornerRadius: 20)
                ShimmerBlock(cornerRadius: 20)
            }
        case .failed:
            VStack(spacing: 3) {
                Text(Strings.Paywall.loadFailed).font(.system(size: 14, weight: .semibold))
                Text(Strings.Paywall.loadFailedHint).font(.system(size: 12.5)).foregroundColor(PaywallColor.text(0.6))
                Button { Task { await viewModel.load() } } label: {
                    Text(Strings.Paywall.retry).font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 18).padding(.vertical, 7).background(Capsule().fill(PaywallColor.white(0.14)))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
            .multilineTextAlignment(.center)
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(planBackground(selected: false))
        case .ready:
            if let offers = viewModel.offers {
                HStack(spacing: 10) {
                    planCard(.year) {
                        HStack {
                            Text(Strings.Paywall.year).font(.system(size: 13.5, weight: .semibold)).foregroundColor(PaywallColor.text(0.8))
                            Spacer(minLength: 4)
                            if let percent = offers.yearSavingPercent {
                                Text(Strings.Paywall.save(percent)).font(.system(size: 11.5, weight: .bold)).foregroundColor(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(PaywallColor.green))
                            }
                        }
                        price(offers.year.displayPrice)
                        Text(Self.markdown(Strings.Paywall.instead(offers.twelveMonths))).font(.system(size: 12)).foregroundColor(PaywallColor.text(0.55))
                            .lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2)
                        Text(Strings.Paywall.perMonth(offers.yearPerMonth)).font(.system(size: 12, weight: .semibold)).foregroundColor(PaywallColor.mint)
                            .lineLimit(1).minimumScaleFactor(0.8).padding(.top, 2)
                    }
                    planCard(.month) {
                        Text(Strings.Paywall.month).font(.system(size: 13.5, weight: .semibold)).foregroundColor(PaywallColor.text(0.8)).padding(.vertical, 2)
                        price(offers.month.displayPrice)
                        Text(Strings.Paywall.monthly).font(.system(size: 12)).foregroundColor(PaywallColor.text(0.55)).padding(.top, 2)
                    }
                }
                .transition(.opacity)
            }
        }
    }

    private static func markdown(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text)) ?? AttributedString(text)
    }

    private func price(_ text: String) -> some View {
        Text(text).font(.system(size: 21, weight: .bold)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7).padding(.top, 7)
    }

    private func planBackground(selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(selected ? PaywallColor.green.opacity(0.16) : PaywallColor.white(0.06))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(selected ? PaywallColor.green : PaywallColor.white(0.12), lineWidth: selected ? 2 : 1))
    }

    private func planCard<Content: View>(_ period: PremiumPeriod, @ViewBuilder content: () -> Content) -> some View {
        let selected = viewModel.selected == period
        return Button { withAnimation(.easeOut(duration: 0.2)) { viewModel.select(period) } } label: {
            VStack(alignment: .leading, spacing: 0) { content() }
                .padding(.horizontal, 14)
                .padding(.vertical, 13)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(planBackground(selected: selected))
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("paywall-plan-\(period.rawValue)")
    }

    private var ctaButton: some View {
        let active = viewModel.canBuy || viewModel.busy == .buying
        return Button { Task { finish(await viewModel.purchase()) } } label: {
            HStack(spacing: 8) {
                if viewModel.busy == .buying { ProgressView().tint(.white).frame(width: 17, height: 17) }
                Text(viewModel.ctaTitle).font(.system(size: 16.5, weight: .bold))
            }
            .foregroundColor(active ? .white : PaywallColor.white(0.4))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 17)
            .background {
                if active {
                    LinearGradient(colors: [PaywallColor.ctaTop, PaywallColor.ctaBottom], startPoint: .topLeading, endPoint: .bottomTrailing)
                } else {
                    PaywallColor.white(0.1)
                }
            }
            .overlay { if viewModel.canBuy && !reduceMotion { Shine() } }
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!viewModel.canBuy)
        .animation(.easeOut(duration: 0.2), value: active)
        .accessibilityIdentifier("paywall-buy")
    }
}

/// A light band that sweeps across the button every 2.8 s.
private struct Shine: View {
    var body: some View {
        TimelineView(.animation) { context in
            GeometryReader { proxy in
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 2.8) / 2.8
                let progress = min(phase / 0.55, 1)
                let eased = progress < 0.5 ? 2 * progress * progress : 1 - pow(-2 * progress + 2, 2) / 2
                LinearGradient(colors: [.white.opacity(0), .white.opacity(0.35), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 70)
                    .rotationEffect(.degrees(10))
                    .offset(x: -80 + (proxy.size.width * 1.1 + 80) * eased)
            }
        }
        .allowsHitTesting(false)
    }
}

/// A placeholder that pulses while the paywall's prices load.
private struct ShimmerBlock: View {
    var cornerRadius: CGFloat
    @State private var bright = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.white.opacity(bright ? 0.11 : 0.05))
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { bright = true } }
    }
}

extension View {
    /// The paywall's entrance: fades in while rising 14 pt.
    func paywallEntrance(_ appeared: Bool, delay: Double, duration: Double = 0.6) -> some View {
        opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : 14)
            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: duration).delay(delay), value: appeared)
    }
}
