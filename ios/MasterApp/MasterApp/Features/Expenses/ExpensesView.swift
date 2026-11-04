import SwiftUI

/// "Расходы" (More → Расходы): one month's total, its split by category and the expenses by day.
struct ExpensesView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @StateObject private var viewModel: ExpensesViewModel
    @State private var editing: Expense?
    @State private var creating = false

    init(repository: ExpensesRepository, requests: RequestCoordinator, isRemote: Bool) {
        _viewModel = StateObject(wrappedValue: ExpensesViewModel(repository: repository, requests: requests, isRemote: isRemote))
    }

    private var isEmpty: Bool { viewModel.phase == .loaded && (viewModel.page?.items.isEmpty ?? true) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                monthSwitcher
                switch viewModel.phase {
                case .loading: skeleton
                case .failed: failure
                case .loaded:
                    if isEmpty { empty } else { summary; list }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 96)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(Strings.Expenses.title)
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isEmpty && viewModel.phase != .failed {
                addButton
                    .disabled(viewModel.phase != .loaded)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
            }
        }
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        .sheet(isPresented: $creating) { ExpenseEditor(expense: nil, viewModel: viewModel).appEnvironment(dependencies) }
        .sheet(item: $editing) { ExpenseEditor(expense: $0, viewModel: viewModel).appEnvironment(dependencies) }
    }

    // MARK: Month

    private var monthSwitcher: some View {
        HStack {
            Button { Task { await viewModel.shift(by: -1) } } label: {
                Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
                    .frame(width: 40, height: 40).background(Circle().fill(AppColor.screenBackground))
            }
            .accessibilityLabel(Strings.Expenses.previousMonth)
            Spacer()
            Text(viewModel.title).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
            Spacer()
            Button { Task { await viewModel.shift(by: 1) } } label: {
                Image(systemName: "chevron.right").font(.system(size: 16, weight: .semibold))
                    .foregroundColor(viewModel.canGoForward ? AppColor.ink : AppColor.chevron)
                    .frame(width: 40, height: 40)
            }
            .disabled(!viewModel.canGoForward)
            .accessibilityLabel(Strings.Expenses.nextMonth)
        }
        .buttonStyle(.plain)
        .padding(4)
        .background(Capsule().fill(AppColor.cardBackground))
    }

    // MARK: Summary

    private var summary: some View {
        let page = viewModel.page
        let shares = viewModel.shares
        return VStack(alignment: .leading, spacing: 12) {
            Text(Strings.Expenses.spentMonth.uppercased()).font(AppFont.eyebrow).tracking(1).foregroundColor(AppColor.textMuted)
            HStack(alignment: .lastTextBaseline) {
                Text(ExpenseFormat.money(page?.totalMinor ?? 0)).font(.system(size: 34, weight: .heavy)).monospacedDigit()
                    .foregroundColor(AppColor.ink).lineLimit(1).minimumScaleFactor(0.6)
                Spacer(minLength: 8)
                Text(Strings.Expenses.count(page?.items.count ?? 0)).font(.system(size: 14)).foregroundColor(AppColor.textSecondary)
            }
            GeometryReader { geometry in
                let total = max(1, page?.totalMinor ?? 1)
                let gaps = CGFloat(max(0, shares.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(shares) { share in
                        Rectangle().fill(share.category.foreground)
                            .frame(width: max(3, (geometry.size.width - gaps) * CGFloat(share.totalMinor) / CGFloat(total)))
                    }
                }
                .frame(width: geometry.size.width, alignment: .leading)
                .clipShape(Capsule())
            }
            .frame(height: 10)
            .padding(.vertical, 2)
            VStack(spacing: 10) {
                ForEach(shares) { share in
                    HStack(spacing: 12) {
                        ExpenseCategoryIcon(category: share.category, size: 30)
                        Text(share.category.title).font(.system(size: 15)).foregroundColor(AppColor.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(ExpenseFormat.money(share.totalMinor)).font(.system(size: 15, weight: .semibold)).monospacedDigit()
                            .foregroundColor(AppColor.ink).fixedSize()
                        Text("\(share.percent)%").font(.system(size: 14)).monospacedDigit().foregroundColor(AppColor.textMuted)
                            .frame(width: 40, alignment: .trailing)
                    }
                }
            }
        }
        .padding(18)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    // MARK: List

    private var list: some View {
        let today = viewModel.page?.today ?? viewModel.today
        return ForEach(viewModel.days) { day in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(ExpenseFormat.header(day.day, today: today)).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
                    Spacer()
                    Text(ExpenseFormat.money(day.totalMinor)).font(.system(size: 14)).monospacedDigit().foregroundColor(AppColor.textMuted)
                }
                .padding(.horizontal, 6)
                .padding(.top, 10)
                VStack(spacing: 0) {
                    ForEach(Array(day.items.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { Rectangle().fill(AppColor.divider).frame(height: 1).padding(.leading, 70) }
                        row(item)
                    }
                }
                .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
            }
        }
    }

    private func row(_ item: Expense) -> some View {
        Button { editing = item } label: {
            HStack(spacing: 14) {
                ExpenseCategoryIcon(category: item.category, size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.category.title).font(.system(size: 15.5, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                    if !item.note.isEmpty {
                        Text(item.note).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary).lineLimit(1)
                    }
                    if item.repeatMonthly {
                        Label(item.isStopped ? Strings.Expenses.stoppedTag : Strings.Expenses.monthly,
                              systemImage: item.isStopped ? "pause.circle" : "arrow.triangle.2.circlepath")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundColor(item.isStopped ? AppColor.textMuted : AppColor.brandDark)
                    }
                }
                Spacer(minLength: 8)
                Text(ExpenseFormat.money(item.amountMinor)).font(.system(size: 15.5, weight: .bold)).monospacedDigit()
                    .foregroundColor(AppColor.ink).fixedSize()
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(viewModel.highlighted == item.id ? AppColor.brandTint : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.3), value: viewModel.highlighted)
    }

    private var addButton: some View {
        Button { creating = true } label: {
            Label(Strings.Expenses.add, systemImage: "plus").font(.system(size: 16, weight: .bold))
        }
        .buttonStyle(AppButtonStyle(variant: .brand))
        .shadow(color: AppColor.brand.opacity(0.25), radius: 12, y: 6)
        .accessibilityIdentifier("expense-add")
    }

    // MARK: States

    private var empty: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                Image(systemName: "list.bullet.rectangle.portrait")
                    .font(.system(size: 26, weight: .semibold)).foregroundColor(AppColor.brand)
                    .frame(width: 64, height: 64)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.brandTint))
                    .padding(.bottom, 8)
                Text(Strings.Expenses.emptyTitle).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink).multilineTextAlignment(.center)
                Text(Strings.Expenses.emptyHint).font(.system(size: 14)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
                addButton.padding(.top, 10)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 28)
            .padding(.horizontal, 22)
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .strokeBorder(AppColor.dashedBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach([ExpenseCategory.materials, .rent, .advertising, .education]) { category in
                    HStack(spacing: 6) {
                        Image(systemName: category.symbol).font(.system(size: 12)).foregroundColor(category.foreground)
                        Text(category.title).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(AppColor.cardBackground))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .padding(.top, 4)
    }

    private var failure: some View {
        VStack(spacing: 8) {
            Image(systemName: "wifi.exclamationmark").font(.system(size: 24, weight: .semibold)).foregroundColor(AppColor.destructive)
                .frame(width: 60, height: 60).background(Circle().fill(AppColor.destructive.opacity(0.1))).padding(.bottom, 6)
            Text(Strings.Expenses.errorTitle).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
            Text(Strings.Expenses.errorHint).font(.system(size: 14)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
            SecondaryButton(title: Strings.Expenses.retry) { Task { await viewModel.load() } }.padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 14) {
                bar(width: 140, height: 10)
                bar(width: 200, height: 30)
                bar(width: nil, height: 10)
                ForEach(0..<4, id: \.self) { _ in
                    HStack(spacing: 12) { Circle().fill(AppColor.placeholderStripeLight).frame(width: 30, height: 30); bar(width: 120, height: 12); Spacer(); bar(width: 70, height: 12) }
                }
            }
            .padding(18)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
            VStack(spacing: 18) {
                ForEach(0..<3, id: \.self) { _ in
                    HStack(spacing: 14) {
                        Circle().fill(AppColor.placeholderStripeLight).frame(width: 44, height: 44)
                        VStack(alignment: .leading, spacing: 6) { bar(width: 110, height: 12); bar(width: 160, height: 10) }
                        Spacer(); bar(width: 60, height: 12)
                    }
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.cardBackground))
        }
        .redacted(reason: .placeholder)
        .accessibilityHidden(true)
    }

    private func bar(width: CGFloat?, height: CGFloat) -> some View {
        Capsule().fill(AppColor.placeholderStripeLight).frame(width: width, height: height).frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// A category's icon in its tinted circle.
struct ExpenseCategoryIcon: View {
    let category: ExpenseCategory
    var size: CGFloat

    var body: some View {
        Image(systemName: category.symbol)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundColor(category.foreground)
            .frame(width: size, height: size)
            .background(Circle().fill(category.fill))
    }
}

/// The design's icon and colors of each category.
extension ExpenseCategory {
    var symbol: String {
        switch self {
        case .materials: return "paintbrush.pointed.fill"
        case .rent: return "storefront.fill"
        case .advertising: return "megaphone.fill"
        case .education: return "graduationcap.fill"
        case .tools: return "wrench.and.screwdriver.fill"
        case .transport: return "car.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }

    /// The icon and the share of the month's bar.
    var foreground: Color {
        switch self {
        case .materials: return Color(hex: 0xD0427A)
        case .rent: return Color(hex: 0x5160D6)
        case .advertising: return Color(hex: 0xB07D00)
        case .education: return Color(hex: 0x1D7FC4)
        case .tools: return Color(hex: 0x9A48C9)
        case .transport: return Color(hex: 0xD0621F)
        case .other: return Color(hex: 0x66737E)
        }
    }

    /// The icon's circle and the selected chip.
    var fill: Color {
        switch self {
        case .materials: return Color(hex: 0xFCE7EF)
        case .rent: return Color(hex: 0xEAECFC)
        case .advertising: return Color(hex: 0xFBF1D0)
        case .education: return Color(hex: 0xE2F0FA)
        case .tools: return Color(hex: 0xF3E6FA)
        case .transport: return Color(hex: 0xFDEADB)
        case .other: return Color(hex: 0xEDF0F2)
        }
    }

    /// Text on [fill], at least 4.5:1.
    var text: Color {
        switch self {
        case .materials: return Color(hex: 0xB0305F)
        case .rent: return Color(hex: 0x3F4CC0)
        case .advertising: return Color(hex: 0x8A6200)
        case .education: return Color(hex: 0x14679F)
        case .tools: return Color(hex: 0x7D33A8)
        case .transport: return Color(hex: 0xAD4C12)
        case .other: return Color(hex: 0x4F5B66)
        }
    }
}
