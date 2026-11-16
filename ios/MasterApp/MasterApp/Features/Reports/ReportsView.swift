import SwiftUI

/// The design's report colors that are not shared tokens.
private enum ReportColor {
    static let bar = Color(hex: 0xCFE9DE)
    static let stripeOnBrand = Color(hex: 0x3FB78D)
    static let stripeOnBar = AppColor.brandTint
    static let emptyBar = Color(hex: 0xEEF1F0)
    static let track = Color(hex: 0xF1F5F3)
    static let loss = Color(hex: 0xB0532F)
    static let lossTint = Color(hex: 0xFBEAE3)
    static let returning = Color(hex: 0x3A7BD5)
    static let lapsed = Color(hex: 0xE08A2E)
    static let lapsedTint = Color(hex: 0xFCEFE0)
    static let lapsedText = Color(hex: 0xB86A1C)
    static let addHint = Color(hex: 0x3F6B5C)
    static let tile = AppColor.screenBackground
    static let skeleton = Color(hex: 0xE5EBE8)
}

/// Report (More → Report): one month's money, visits, workload, clients and top services.
/// [expenses] builds the Expenses screen of a month, so this feature doesn't reach into that one.
struct ReportsView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var subscription: SubscriptionStore
    @StateObject private var viewModel: ReportsViewModel
    @State private var expensesMonth: String?
    @State private var isPaywallPresented = false
    @State private var isSubscriptionShown = false
    private let expenses: (String) -> AnyView

    init(repository: ReportsRepository, expenses: @escaping (String) -> AnyView) {
        _viewModel = StateObject(wrappedValue: ReportsViewModel(repository: repository))
        self.expenses = expenses
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                monthSwitcher
                switch viewModel.phase {
                case .loading: skeleton
                case .failed: failure
                case .loaded:
                    if viewModel.isEmpty { empty } else if let page = viewModel.page { content(page) }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 28)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(Strings.Report.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        .navigationDestination(isPresented: Binding(get: { expensesMonth != nil }, set: { if !$0 { expensesMonth = nil } })) {
            if let expensesMonth { expenses(expensesMonth) }
        }
        .fullScreenCover(isPresented: $isPaywallPresented, onDismiss: {
            if subscription.status?.isRunning == true { Task { await viewModel.load() } }
        }) { PaywallView(store: subscription, opensReport: true, onShowSubscription: { isSubscriptionShown = true }) }
        .navigationDestination(isPresented: $isSubscriptionShown) { SubscriptionView(store: subscription) }
    }

    @ViewBuilder private func content(_ page: ReportMonth) -> some View {
        if viewModel.isCurrentMonth { partialNote(page) }
        hero(page)
        if page.locked { locked(page) } else { details(page) }
    }

    @ViewBuilder private func details(_ page: ReportMonth) -> some View {
        trend(page)
        if viewModel.hasVisits { visits(page) } else { noVisits }
        if viewModel.hasDoneVisits {
            load(page)
            clients(page)
            topServices(page)
        }
    }

    private func openExpenses() { expensesMonth = viewModel.shownMonth }

    // MARK: Locked (Free)

    /// Free sees the money figures; the rest of the report shows blurred over sample data, under an offer of Premium.
    private func locked(_ page: ReportMonth) -> some View {
        let sample = MockReportsRepository.sample(month: page.month, today: page.today)
        return ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 10) {
                trend(sample)
                visits(sample)
                clients(sample)
                topServices(sample)
            }
            .frame(maxHeight: 500, alignment: .top)
            .clipped()
            .blur(radius: 7)
            .opacity(0.75)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            lockCard.padding(.horizontal, 14).padding(.top, 56)
        }
    }

    private var lockCard: some View {
        VStack(spacing: 0) {
            JazuFlower(size: 44, dark: false)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color(hex: 0xE7F5EF)))
            Text(Strings.Report.lockedTitle).font(.system(size: 18, weight: .bold)).foregroundColor(AppColor.ink).padding(.top, 14)
            Text(Strings.Report.lockedText).font(.system(size: 13.5)).lineSpacing(2).foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center).padding(.top, 6)
            Button { isPaywallPresented = true } label: {
                Text(subscription.offersTrial ? Strings.Paywall.ctaTrial : Strings.Paywall.ctaBuy)
                    .font(.system(size: 15.5, weight: .semibold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).padding(.vertical, 15).background(Capsule().fill(AppColor.brand))
            }
            .buttonStyle(.plain)
            .padding(.top, 16)
            .accessibilityIdentifier("report-unlock")
            Text(subscription.offersTrial ? Strings.Paywall.trialBadge : Strings.Paywall.cancelAnytime)
                .font(.system(size: 12)).foregroundColor(AppColor.textMuted).padding(.top, 8)
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 18)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(AppColor.cardBackground)
            .shadow(color: AppColor.ink.opacity(0.16), radius: 20, y: 14))
    }

    private func card<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    private func cardTitle(_ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
            Spacer(minLength: 8)
            if let trailing { Text(trailing).font(.system(size: 12)).foregroundColor(AppColor.textMuted).lineLimit(1) }
        }
    }

    private func tile<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .padding(.horizontal, 13)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ReportColor.tile))
    }

    // MARK: Month

    private var monthSwitcher: some View {
        HStack {
            Button { Task { await viewModel.shift(by: -1) } } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
                    .frame(width: 36, height: 36).background(Circle().fill(AppColor.screenBackground))
            }
            .accessibilityLabel(Strings.Expenses.previousMonth)
            .accessibilityIdentifier("report-previous")
            Spacer()
            Text(viewModel.title).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
            Spacer()
            Button { Task { await viewModel.shift(by: 1) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold))
                    .foregroundColor(viewModel.canGoForward ? AppColor.ink : AppColor.chevron)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(viewModel.canGoForward ? AppColor.screenBackground : Color.clear))
            }
            .disabled(!viewModel.canGoForward)
            .accessibilityLabel(Strings.Expenses.nextMonth)
            .accessibilityIdentifier("report-next")
        }
        .buttonStyle(.plain)
        .padding(6)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    private func partialNote(_ page: ReportMonth) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "clock").font(.system(size: 15, weight: .medium)).foregroundColor(AppColor.brand)
            Text(Strings.Report.partial(month: ReportFormat.monthName(page.month), day: ReportFormat.day(page.today)))
                .font(.system(size: 13, weight: .medium)).foregroundColor(Color(hex: 0x5B646D))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.cardBackground))
    }

    // MARK: Money

    private func comparisonBadge(fontSize: CGFloat, horizontal: CGFloat, vertical: CGFloat) -> some View {
        Group {
            if let percent = viewModel.comparisonPercent {
                let arrow = percent > 0 ? "▲ " : percent < 0 ? "▼ " : ""
                Text("\(arrow)\(abs(percent))% \(Strings.Report.versus(month: comparedMonthNumber))")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundColor(percent >= 0 ? AppColor.brandDark : ReportColor.loss)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, horizontal)
                    .padding(.vertical, vertical)
                    .background(Capsule().fill(percent >= 0 ? AppColor.brandTint : ReportColor.lossTint))
            }
        }
    }

    /// "10" when October is the month compared against.
    private var comparedMonthNumber: String { String(ReportFormat.shift(month: viewModel.shownMonth, by: -1).suffix(2)) }

    private func hero(_ page: ReportMonth) -> some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                Text((viewModel.hasExpenses ? Strings.Report.heroProfit : Strings.Report.heroIncome).uppercased())
                    .font(AppFont.eyebrow).tracking(1).foregroundColor(AppColor.textMuted)
                HStack(spacing: 10) {
                    Text(viewModel.hasExpenses ? ReportFormat.signedMoney(page.profitMinor) : ReportFormat.money(page.incomeMinor))
                        .font(.system(size: 34, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundColor(viewModel.isProfitNegative ? ReportColor.loss : AppColor.ink)
                    Spacer(minLength: 0)
                    if !viewModel.hasExpenses { comparisonBadge(fontSize: 12, horizontal: 10, vertical: 4) }
                }
                .padding(.top, 6)
                if let hint = viewModel.profitHint {
                    Text(hint).font(.system(size: 12.5)).foregroundColor(ReportColor.loss).padding(.top, 4)
                }
                if viewModel.hasExpenses { moneyTiles(page) } else { addExpenses }
                Text(Strings.Report.footnote).font(.system(size: 11.5)).foregroundColor(AppColor.textMuted).padding(.top, 12)
            }
        }
    }

    private func moneyTiles(_ page: ReportMonth) -> some View {
        HStack(alignment: .top, spacing: 8) {
            tile {
                VStack(alignment: .leading, spacing: 3) {
                    Text(Strings.Report.income).font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
                    Text(ReportFormat.money(page.incomeMinor)).font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundColor(AppColor.ink)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    comparisonBadge(fontSize: 11, horizontal: 8, vertical: 3).padding(.top, 3)
                }
            }
            Button(action: openExpenses) {
                tile {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(Strings.Report.expenses).font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundColor(AppColor.chevron)
                        }
                        Text(ReportFormat.money(page.expensesMinor)).font(.system(size: 16, weight: .bold)).monospacedDigit().foregroundColor(AppColor.ink)
                            .lineLimit(1).minimumScaleFactor(0.7)
                        Text(Strings.Report.openExpenses).font(.system(size: 11.5, weight: .semibold)).foregroundColor(AppColor.brandDark).padding(.top, 3)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("report-open-expenses")
        }
        .padding(.top, 14)
    }

    private var addExpenses: some View {
        Button(action: openExpenses) {
            HStack(spacing: 12) {
                Image(systemName: "plus").font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.brand)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(AppColor.cardBackground))
                VStack(alignment: .leading, spacing: 1) {
                    Text(Strings.Report.addExpenses).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.brandDark)
                    Text(Strings.Report.addExpensesHint).font(.system(size: 12.5)).foregroundColor(ReportColor.addHint)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.brandDark)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.brandTint))
        }
        .buttonStyle(.plain)
        .padding(.top, 14)
        .accessibilityIdentifier("report-add-expenses")
    }

    // MARK: Trend

    private func trend(_ page: ReportMonth) -> some View {
        let top = max(1, page.trend.map(\.incomeMinor).max() ?? 1)
        return card {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle(Strings.Report.chartTitle, trailing: Strings.Report.chartSum(ReportFormat.money(viewModel.trendTotalMinor)))
                HStack(alignment: .bottom, spacing: 8) {
                    ForEach(page.trend) { point in
                        trendBar(point, height: point.incomeMinor > 0 ? max(4, CGFloat(point.incomeMinor) / CGFloat(top) * 96) : 2)
                    }
                }
                .frame(height: 136, alignment: .bottom)
            }
        }
    }

    private func trendBar(_ point: ReportTrendPoint, height: CGFloat) -> some View {
        let selected = point.month == viewModel.shownMonth
        let running = point.month == viewModel.currentMonth
        return Button { Task { await viewModel.select(point.month) } } label: {
            VStack(spacing: 5) {
                Text(ReportFormat.compact(point.incomeMinor)).font(.system(size: 10.5, weight: selected ? .bold : .medium)).monospacedDigit()
                    .foregroundColor(selected ? AppColor.ink : AppColor.textMuted).lineLimit(1).minimumScaleFactor(0.7)
                StripedBar(color: selected ? AppColor.brand : ReportColor.bar, stripe: selected ? ReportColor.stripeOnBrand : ReportColor.stripeOnBar, striped: running)
                    .frame(maxWidth: 38)
                    .frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(ReportFormat.shortMonth(point.month)).font(.system(size: 11.5, weight: selected ? .bold : .medium))
                    .foregroundColor(selected ? AppColor.ink : AppColor.textMuted).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("report-bar-\(point.month)")
    }

    // MARK: Visits

    private var noVisits: some View {
        card {
            VStack(spacing: 4) {
                Text(Strings.Report.noVisitsTitle).font(.system(size: 15, weight: .bold)).foregroundColor(AppColor.ink).multilineTextAlignment(.center)
                Text(Strings.Report.noVisitsHint).font(.system(size: 13)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private func stat(_ title: String, _ value: String, color: Color = AppColor.ink) -> some View {
        tile {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 12)).foregroundColor(AppColor.textSecondary).lineLimit(1)
                Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundColor(color).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
    }

    private func visits(_ page: ReportMonth) -> some View {
        card {
            VStack(alignment: .leading, spacing: 12) {
                cardTitle(Strings.Report.visits)
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        stat(Strings.Report.done, "\(page.visits.done)")
                        stat(Strings.Report.average, page.visits.done > 0 ? ReportFormat.money(page.visits.averageMinor) : "—")
                    }
                    HStack(spacing: 8) {
                        stat(Strings.Report.cancelled, "\(page.visits.cancelled)")
                        stat(Strings.Report.noShow, "\(page.visits.noShow)", color: page.visits.noShow > 0 ? ReportColor.loss : AppColor.ink)
                    }
                }
                if page.visits.noShowLossMinor > 0 {
                    HStack {
                        Text(Strings.Report.loss).font(.system(size: 13, weight: .medium))
                        Spacer(minLength: 8)
                        Text(ReportFormat.money(page.visits.noShowLossMinor)).font(.system(size: 14, weight: .bold)).monospacedDigit()
                    }
                    .foregroundColor(ReportColor.loss)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(ReportColor.lossTint))
                }
            }
        }
    }

    // MARK: Workload

    private func load(_ page: ReportMonth) -> some View {
        let top = max(1, page.load.weekdays.max() ?? 1)
        return card {
            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    cardTitle(Strings.Report.load)
                    Text(Strings.Report.loadHint).font(.system(size: 12.5)).foregroundColor(AppColor.textMuted)
                }
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(Array(page.load.weekdays.enumerated()), id: \.offset) { index, count in
                        let isTop = index == viewModel.busiestWeekday
                        VStack(spacing: 5) {
                            Text(count > 0 ? "\(count)" : " ").font(.system(size: 11, weight: isTop ? .bold : .medium)).monospacedDigit()
                                .foregroundColor(isTop ? AppColor.ink : AppColor.textMuted)
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(count == 0 ? ReportColor.emptyBar : isTop ? AppColor.brand : ReportColor.bar)
                                .frame(maxWidth: 30)
                                .frame(height: max(3, CGFloat(count) / CGFloat(top) * 72))
                            Text(ReportFormat.weekdayShort(index)).font(.system(size: 11.5, weight: isTop ? .bold : .medium))
                                .foregroundColor(isTop ? AppColor.ink : AppColor.textMuted)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 110, alignment: .bottom)
                if let busiest = page.load.busiest {
                    HStack(spacing: 12) {
                        Image(systemName: "clock").font(.system(size: 16, weight: .medium)).foregroundColor(AppColor.brand)
                            .frame(width: 34, height: 34)
                            .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(AppColor.cardBackground))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Strings.Report.busiest).font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
                            Text(ReportFormat.busiest(busiest)).font(.system(size: 15, weight: .bold)).foregroundColor(AppColor.ink)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 13)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ReportColor.tile))
                }
            }
        }
    }

    // MARK: Clients

    private func clientStat(_ title: String, _ value: Int, dot: Color) -> some View {
        tile {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(dot).frame(width: 8, height: 8)
                    Text(title).font(.system(size: 12)).foregroundColor(AppColor.textSecondary).lineLimit(1)
                }
                Text("\(value)").font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundColor(AppColor.ink)
            }
        }
    }

    private func clients(_ page: ReportMonth) -> some View {
        card {
            VStack(alignment: .leading, spacing: 0) {
                cardTitle(Strings.Report.clients, trailing: Strings.Report.clientsMonth(page.clients.new + page.clients.returning))
                HStack(spacing: 8) {
                    clientStat(Strings.Report.clientsNew, page.clients.new, dot: AppColor.brand)
                    clientStat(Strings.Report.clientsReturning, page.clients.returning, dot: ReportColor.returning)
                }
                .padding(.top, 12)
                GeometryReader { geometry in
                    let total = CGFloat(max(1, page.clients.new + page.clients.returning))
                    let width = max(0, geometry.size.width - 2)
                    HStack(spacing: 2) {
                        AppColor.brand.frame(width: width * CGFloat(page.clients.new) / total)
                        ReportColor.returning.frame(width: width * CGFloat(page.clients.returning) / total)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                }
                .frame(height: 8)
                .padding(.top, 10)
                if let lapsed = page.clients.lapsed { lapsedRow(lapsed) }
            }
        }
    }

    private func lapsedRow(_ count: Int) -> some View {
        Button { router.showLapsedClients() } label: {
            HStack(spacing: 10) {
                Circle().fill(ReportColor.lapsed).frame(width: 10, height: 10)
                VStack(alignment: .leading, spacing: 1) {
                    Text(Strings.Report.lapsed).font(.system(size: 14.5, weight: .medium)).foregroundColor(AppColor.ink)
                    Text(Strings.Report.lapsedHint).font(.system(size: 12)).foregroundColor(AppColor.textMuted)
                }
                Spacer(minLength: 8)
                Text("\(count)").font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundColor(ReportColor.lapsedText)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(Capsule().fill(ReportColor.lapsedTint))
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.chevron)
            }
            .padding(.top, 12)
            .padding(.bottom, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .overlay(alignment: .top) { Rectangle().fill(ReportColor.track).frame(height: 1) }
        .padding(.top, 12)
        .accessibilityIdentifier("report-lapsed")
    }

    // MARK: Top services

    private func topServices(_ page: ReportMonth) -> some View {
        let top = CGFloat(max(1, page.topServices.first?.totalMinor ?? 1))
        return card {
            VStack(alignment: .leading, spacing: 8) {
                cardTitle(Strings.Report.top, trailing: Strings.Report.beforeDiscounts)
                VStack(spacing: 0) {
                    ForEach(page.topServices) { service in
                        let color = ServicePalette.display(service.color ?? "#0F9E72")
                        VStack(spacing: 7) {
                            HStack(spacing: 10) {
                                RoundedRectangle(cornerRadius: 4).fill(color).frame(width: 8, height: 22)
                                Text(service.name).font(.system(size: 14.5, weight: .medium)).foregroundColor(AppColor.ink).lineLimit(1)
                                Spacer(minLength: 4)
                                Text("× \(service.count)").font(.system(size: 12.5)).monospacedDigit().foregroundColor(AppColor.textMuted).fixedSize()
                                Text(ReportFormat.money(service.totalMinor)).font(.system(size: 14.5, weight: .bold)).monospacedDigit().foregroundColor(AppColor.ink)
                                    .fixedSize().frame(minWidth: 92, alignment: .trailing)
                            }
                            GeometryReader { geometry in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(ReportColor.track)
                                    Capsule().fill(color.opacity(0.55)).frame(width: geometry.size.width * CGFloat(service.totalMinor) / top)
                                }
                            }
                            .frame(height: 5)
                            .padding(.leading, 18)
                        }
                        .padding(.vertical, 9)
                    }
                }
            }
        }
    }

    // MARK: States

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.bar").font(.system(size: 26, weight: .semibold)).foregroundColor(AppColor.brand)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.brandTint))
                .padding(.bottom, 10)
            Text(Strings.Report.emptyTitle).font(.system(size: 18, weight: .bold)).foregroundColor(AppColor.ink)
            Text(viewModel.isCurrentMonth ? Strings.Report.emptyCurrent : Strings.Report.emptyPast)
                .font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .padding(.horizontal, 24)
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(AppColor.chevron, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .padding(.top, 4)
    }

    private var failure: some View {
        VStack(spacing: 6) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 24, weight: .semibold)).foregroundColor(ReportColor.loss)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(ReportColor.lossTint))
                .padding(.bottom, 10)
            Text(Strings.Report.errorTitle).font(.system(size: 18, weight: .bold)).foregroundColor(AppColor.ink).multilineTextAlignment(.center)
            Text(Strings.Expenses.errorHint).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
            SecondaryButton(title: Strings.Expenses.retry) { Task { await viewModel.load() } }.padding(.top, 14)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 32)
        .padding(.bottom, 22)
        .padding(.horizontal, 24)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(AppColor.cardBackground))
        .padding(.top, 4)
    }

    private var skeleton: some View {
        VStack(spacing: 10) {
            card {
                VStack(alignment: .leading, spacing: 12) {
                    bar(width: 130, height: 10)
                    bar(width: 210, height: 32)
                    HStack(spacing: 10) { tilePlaceholder(height: 52); tilePlaceholder(height: 52) }.padding(.top, 6)
                }
            }
            card {
                HStack(alignment: .bottom, spacing: 12) {
                    ForEach([0.4, 0.55, 0.48, 0.7, 0.82, 0.3], id: \.self) { share in
                        RoundedRectangle(cornerRadius: 8).fill(ReportColor.skeleton).frame(height: 114 * share).frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 114, alignment: .bottom)
            }
            card {
                VStack(spacing: 8) {
                    HStack(spacing: 8) { tilePlaceholder(height: 62); tilePlaceholder(height: 62) }
                    HStack(spacing: 8) { tilePlaceholder(height: 62); tilePlaceholder(height: 62) }
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat, height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 6).fill(ReportColor.skeleton).frame(width: width, height: height)
    }

    private func tilePlaceholder(height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ReportColor.emptyBar).frame(height: height).frame(maxWidth: .infinity)
    }
}

/// A chart bar; diagonal stripes mark a month that isn't over.
private struct StripedBar: View {
    let color: Color
    let stripe: Color
    let striped: Bool

    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(color))
            guard striped else { return }
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 10
            }
            context.stroke(path, with: .color(stripe), lineWidth: 3)
        }
    }
}
