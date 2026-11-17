import StoreKit
import SwiftUI
import UIKit

/// More → Subscription: the plan, its dates and where it was bought, managing it in the store, and what
/// Premium includes.
struct SubscriptionView: View {
    @ObservedObject var store: SubscriptionStore
    @State private var paywall: PremiumPeriod?
    @State private var offers: PremiumOffers?
    @State private var isRestoring = false
    @State private var failure: String?

    private static let heroBackground = Color(hex: 0x101613)
    private static let rowDivider = Color(hex: 0xF1F5F3)
    private static let warnFill = Color(hex: 0xFFF1E6)
    private static let warnText = Color(hex: 0x7A4A2A)
    private static let canceledPill = Color(hex: 0xF2A06A)
    private static let canceledPillText = Color(hex: 0x3A2119)

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                switch store.phase {
                case .idle, .loading where store.plan == nil: skeleton
                case .failed where store.plan == nil: failureCard
                default: if let plan = store.plan { content(plan) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(Strings.Subscription.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .task {
            await store.load()
            offers = try? await store.catalog.offers()
        }
        .refreshable { await store.load() }
        .fullScreenCover(item: $paywall) { period in PaywallView(store: store, selected: period) }
        .alert(failure ?? "", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button(Strings.Common.ok, role: .cancel) {}
        }
    }

    // MARK: States

    private var skeleton: some View {
        VStack(spacing: 10) {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Color(hex: 0xE5EBE8)).frame(height: 150)
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(Color(hex: 0xE5EBE8)).frame(height: 230)
            Capsule().fill(Color(hex: 0xE5EBE8)).frame(height: 52)
        }
        .accessibilityHidden(true)
    }

    private var failureCard: some View {
        VStack(spacing: 0) {
            Text(verbatim: "!").font(.system(size: 22, weight: .bold)).foregroundColor(Color(hex: 0xB0532F))
                .frame(width: 48, height: 48).background(Circle().fill(Color(hex: 0xFBEAE3)))
                .accessibilityHidden(true)
            Text(Strings.Subscription.loadFailed).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink).padding(.top, 12)
            Text(Strings.Subscription.loadFailedHint).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center).padding(.top, 6)
            Button { Task { await store.load() } } label: {
                Text(Strings.Paywall.retry).font(.system(size: 14.5, weight: .semibold)).foregroundColor(.white)
                    .padding(.horizontal, 26).padding(.vertical, 12).background(Capsule().fill(AppColor.brand))
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 28)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    @ViewBuilder private func content(_ plan: SubscriptionPlan) -> some View {
        let status = plan.status
        hero(plan, status: status)
        if status != .free { details(plan, status: status) }
        if status.isRunning, let reminders = plan.reminders { remindersCard(reminders) }
        if let note = note(plan, status: status) {
            let warn = status == .canceled || status == .expired
            Text(note).font(.system(size: 13)).lineSpacing(2).foregroundColor(warn ? Self.warnText : AppColor.brandTintText)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(warn ? Self.warnFill : AppColor.brandTint))
        }
        if let cta = cta(status) {
            Button { paywall = plan.period ?? .year } label: {
                Text(cta).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 16).background(Capsule().fill(AppColor.brand))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("subscription-cta")
        }
        if status.isRunning {
            Button { manage(plan) } label: {
                Text(plan.store == .google ? Strings.Subscription.manageGoogle : Strings.Subscription.manageApple)
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                    .frame(maxWidth: .infinity).padding(.vertical, 15).background(Capsule().fill(AppColor.cardBackground))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("subscription-manage")
        }
        if (status == .trial || status == .active), plan.store != .google, let period = plan.period {
            Button { paywall = period.other } label: {
                Text(changeTitle(from: period)).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.brandDark)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.plain)
        }
        features(locked: status.isLocked)
        Button { Task { await restore() } } label: {
            HStack(spacing: 7) {
                if isRestoring { ProgressView().scaleEffect(0.7).frame(width: 13, height: 13) }
                Text(isRestoring ? Strings.Paywall.restoring : Strings.Paywall.restore).font(.system(size: 13.5, weight: .semibold))
            }
            .foregroundColor(Color(hex: 0x5B646D))
            .padding(.vertical, 8)
        }
        .buttonStyle(.plain)
        .disabled(isRestoring)
    }

    // MARK: Parts

    private func hero(_ plan: SubscriptionPlan, status: SubscriptionStatus) -> some View {
        let (pill, pillFill, pillText) = Self.pill(status)
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 0) {
                Text(pill).font(.system(size: 11.5, weight: .bold)).foregroundColor(pillText)
                    .padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(pillFill))
                Text(verbatim: "Jazu Premium").font(.system(size: 23, weight: .bold)).tracking(-0.4).padding(.top, 10)
                Text(heroLine(plan, status: status)).font(.system(size: 13.5)).foregroundColor(Color(hex: 0xEEF3F1).opacity(0.7)).padding(.top, 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            JazuFlower(size: 74, dark: true)
        }
        .foregroundColor(Color(hex: 0xEEF3F1))
        .padding(.leading, 20).padding(.trailing, 18).padding(.vertical, 18)
        .background(
            ZStack(alignment: .topTrailing) {
                Self.heroBackground
                Circle().fill(RadialGradient(colors: [Color(hex: 0x19A678).opacity(0.45), Color(hex: 0x19A678).opacity(0)],
                                             center: .center, startRadius: 0, endRadius: 66))
                    .frame(width: 190, height: 190).offset(x: 40, y: -50)
            }
            .clipShape(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)))
    }

    private static func pill(_ status: SubscriptionStatus) -> (String, Color, Color) {
        switch status {
        case .free: return (Strings.Subscription.pillFree, Color.white.opacity(0.12), Color(hex: 0xEEF3F1))
        case .trial: return (Strings.Subscription.pillTrial, Color(hex: 0x19A678), .white)
        case .active: return (Strings.Subscription.pillActive, Color(hex: 0x19A678), .white)
        case .canceled: return (Strings.Subscription.pillCanceled, canceledPill, canceledPillText)
        case .expired: return (Strings.Subscription.pillExpired, canceledPill, canceledPillText)
        }
    }

    private func until(_ plan: SubscriptionPlan) -> String { plan.expiresAt.map(SubscriptionFormat.date) ?? "" }

    private func heroLine(_ plan: SubscriptionPlan, status: SubscriptionStatus) -> String {
        switch status {
        case .free: return Strings.Subscription.heroFree
        case .trial: return Strings.Subscription.heroTrial(until(plan))
        case .active: return Strings.Subscription.heroActive(until(plan))
        case .canceled: return Strings.Subscription.heroCanceled(until(plan))
        case .expired: return Strings.Subscription.heroExpired(until(plan))
        }
    }

    private func price(_ plan: SubscriptionPlan) -> String? {
        guard plan.store == .apple, let period = plan.period, let offer = offers?.offer(period) else { return nil }
        return offer.displayPrice
    }

    private func details(_ plan: SubscriptionPlan, status: SubscriptionStatus) -> some View {
        var rows: [(String, String)] = []
        var planName = plan.period.map { $0 == .year ? Strings.Subscription.planYear : Strings.Subscription.planMonth } ?? "Premium"
        if let price = price(plan), let period = plan.period {
            planName += " · " + (period == .year ? Strings.Paywall.perYear(price) : Strings.Paywall.perMonth(price))
        }
        rows.append((Strings.Subscription.rowPlan, planName))
        let statusText: String
        switch status {
        case .trial: statusText = Strings.Subscription.statusTrial
        case .canceled: statusText = Strings.Subscription.statusCanceled
        case .expired: statusText = Strings.Subscription.statusExpired
        default: statusText = Strings.Subscription.statusActive
        }
        rows.append((Strings.Subscription.rowStatus, statusText))
        if let started = plan.startedAt { rows.append((Strings.Subscription.rowStarted, SubscriptionFormat.date(started))) }
        if let store = plan.store { rows.append((Strings.Subscription.rowStore, store == .apple ? Strings.Subscription.storeApple : Strings.Subscription.storeGoogle)) }
        let charge = [until(plan), price(plan)].compactMap { $0 }.joined(separator: " · ")
        switch status {
        case .trial: rows.append((Strings.Subscription.rowFirstCharge, charge))
        case .active: rows.append((Strings.Subscription.rowNextCharge, charge))
        case .canceled: rows.append((Strings.Subscription.rowAccessUntil, until(plan)))
        default: rows.append((Strings.Subscription.rowEnded, until(plan)))
        }
        rows.append((Strings.Subscription.rowAutoRenew, plan.autoRenew ? Strings.Subscription.autoRenewOn : Strings.Subscription.autoRenewOff))
        return VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(row.0).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary).fixedSize()
                    Spacer(minLength: 0)
                    Text(row.1).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink).multilineTextAlignment(.trailing)
                }
                .padding(.vertical, 13)
                .overlay(alignment: .bottom) { if index < rows.count - 1 { Self.rowDivider.frame(height: 1) } }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    /// "Напоминания в WhatsApp · 12 из 150 в этом месяце" with a bar; a note once the month's limit is reached.
    private func remindersCard(_ reminders: ReminderUsage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(Strings.Subscription.remindersTitle).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary)
                Spacer(minLength: 0)
                Text(Strings.Subscription.remindersUsed(reminders.used, of: reminders.limit))
                    .font(.system(size: 14, weight: .semibold)).monospacedDigit()
                    .foregroundColor(reminders.isFull ? Self.warnText : AppColor.ink)
                    .multilineTextAlignment(.trailing)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(AppColor.screenBackground)
                    Capsule().fill(reminders.isFull ? Self.canceledPill : AppColor.brand)
                        .frame(width: max(reminders.used > 0 ? 6 : 0, proxy.size.width * reminders.fraction))
                }
            }
            .frame(height: 6)
            .accessibilityHidden(true)
            if reminders.isFull {
                Text(Strings.Subscription.remindersFull).font(.system(size: 12.5)).foregroundColor(Self.warnText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("subscription-reminders")
    }

    private func note(_ plan: SubscriptionPlan, status: SubscriptionStatus) -> String? {
        switch status {
        case .trial: return Strings.Subscription.noteTrial(until(plan))
        case .canceled: return Strings.Subscription.noteCanceled(until(plan))
        case .expired: return Strings.Subscription.noteExpired
        case .active: return plan.store == .google ? Strings.Subscription.noteGoogle : nil
        case .free: return nil
        }
    }

    private func cta(_ status: SubscriptionStatus) -> String? {
        switch status {
        case .free: return store.offersTrial ? Strings.Paywall.ctaTrial : Strings.Paywall.ctaBuy
        case .expired: return Strings.Paywall.ctaBuy
        case .canceled: return Strings.Subscription.resume
        case .trial, .active: return nil
        }
    }

    private func changeTitle(from period: PremiumPeriod) -> String {
        guard period == .month else { return Strings.Subscription.toMonth }
        return Strings.Subscription.toYear(offers?.yearSavingPercent ?? 33)
    }

    private func features(locked: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text((locked ? Strings.Subscription.featuresLocked : Strings.Subscription.featuresIncluded).uppercased())
                .font(.system(size: 12, weight: .bold)).tracking(0.5).foregroundColor(AppColor.textMuted).padding(.bottom, 4)
            ForEach(Array(PremiumFeature.allCases.enumerated()), id: \.element) { index, feature in
                HStack(spacing: 12) {
                    Image(systemName: locked ? "lock.fill" : "checkmark").font(.system(size: 10, weight: .bold))
                        .foregroundColor(locked ? AppColor.textMuted : AppColor.brand)
                        .frame(width: 24, height: 24).background(Circle().fill(locked ? AppColor.screenBackground : AppColor.brandTint))
                    Text(feature.title).font(.system(size: 14.5, weight: .medium)).foregroundColor(AppColor.ink)
                    Spacer(minLength: 0)
                }
                .padding(.vertical, 11)
                .overlay(alignment: .bottom) { if index < PremiumFeature.allCases.count - 1 { Self.rowDivider.frame(height: 1) } }
            }
        }
        .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 4)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    // MARK: Actions

    private func manage(_ plan: SubscriptionPlan) {
        if plan.store == .google {
            if let url = URL(string: "https://play.google.com/store/account/subscriptions") { UIApplication.shared.open(url) }
            return
        }
        guard let scene = UIApplication.shared.connectedScenes.first(where: { $0.activationState == .foregroundActive }) as? UIWindowScene else { return }
        Task {
            try? await AppStore.showManageSubscriptions(in: scene)
            await store.refresh()
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        do {
            SuccessBanner.show(try await store.restore() ? Strings.Paywall.restored : Strings.Paywall.nothingToRestore)
        } catch is CancellationError {
        } catch {
            failure = Strings.Paywall.failed
        }
    }
}
