import SwiftUI

/// "Акции" (More → Акции): running, planned and finished promotions; "+" opens the editor.
struct PromotionsView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var subscription: SubscriptionStore
    @EnvironmentObject private var router: AppRouter
    @State private var isPaywallPresented = false
    @StateObject private var viewModel: PromotionsViewModel
    @State private var editing: Promotion?
    @State private var creating = false
    @State private var showFinished = false

    init(store: PromotionsStore) {
        _viewModel = StateObject(wrappedValue: PromotionsViewModel(store: store))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if viewModel.isEmpty {
                    empty
                } else {
                    section(L("promotions.active"), viewModel.items(.active))
                    section(L("promotions.planned"), viewModel.items(.planned))
                    let finished = viewModel.items(.finished).reversed()
                    if !finished.isEmpty {
                        Button { withAnimation(.easeInOut(duration: 0.2)) { showFinished.toggle() } } label: {
                            HStack {
                                Text(L("promotions.finished")).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
                                Spacer()
                                Text(showFinished ? L("promotions.collapse") + " ˄" : "\(finished.count) ˅")
                                    .font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.textSecondary)
                            }
                            .padding(.horizontal, 4)
                            .padding(.top, 10)
                        }
                        .buttonStyle(.plain)
                        if showFinished { ForEach(Array(finished)) { card($0) } }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(L("promotions.title"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { create() } label: { Image(systemName: "plus") }.accessibilityLabel(L("promotions.new"))
            }
        }
        .task { await viewModel.load() }
        .refreshable { await viewModel.load() }
        .sheet(isPresented: $creating) { PromotionEditor(promotion: nil, viewModel: viewModel).appEnvironment(dependencies) }
        .sheet(item: $editing) { PromotionEditor(promotion: $0, viewModel: viewModel).appEnvironment(dependencies) }
        .premiumPaywall(isPresented: $isPaywallPresented, store: subscription) { router.showSubscription() }
    }

    private func create() {
        if subscription.isLocked { isPaywallPresented = true } else { creating = true }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            PriceTagIcon(size: 26, color: DiscountStyle.text)
                .frame(width: 52, height: 52)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DiscountStyle.fill))
                .padding(.bottom, 6)
            Text(L("promotions.emptyTitle")).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
            Text(L("promotions.emptyHint")).font(.system(size: 13)).foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
            Button(L("promotions.create")) { create() }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(Color(hex: 0x0B7A58))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(AppColor.brandTint))
                .padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 30)
        .padding(.horizontal, 20)
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(Color(hex: 0xCFDAD5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        .padding(.top, 8)
    }

    @ViewBuilder private func section(_ title: String, _ items: [Promotion]) -> some View {
        if !items.isEmpty {
            Text(title).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink).padding(.horizontal, 4).padding(.top, 10)
            ForEach(items) { card($0) }
        }
    }

    private func card(_ promotion: Promotion) -> some View {
        let status = viewModel.status(of: promotion)
        let badge = promotion.discount.badge
        return Button { editing = promotion } label: {
            HStack(spacing: 14) {
                // The figure shrinks with its length so it always fits on one line.
                Text(badge)
                    .font(.system(size: badge.count <= 4 ? 17 : badge.count <= 6 ? 14 : 12, weight: .heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .foregroundColor(status == .finished ? Color(hex: 0x9AA2AA) : DiscountStyle.text)
                    .frame(width: 64, height: 52)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(status == .finished ? Color(hex: 0xF1F3F5) : DiscountStyle.fill))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(promotion.name).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                        Spacer(minLength: 4)
                        statusPill(status, promotion)
                    }
                    Text(String(format: L("promotions.onAll"), badge)).font(.system(size: 13)).foregroundColor(AppColor.textSecondary)
                    Text(PromotionFormat.range(promotion.start, promotion.end)).font(.system(size: 12)).foregroundColor(Color(hex: 0x9AA2AA))
                }
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
        }
        .buttonStyle(.plain)
    }

    private func statusPill(_ status: Promotion.Status, _ promotion: Promotion) -> some View {
        let (title, fill, text): (String, Color, Color) = {
            switch status {
            case .active: return (L("promotions.statusActive"), AppColor.brandTint, Color(hex: 0x0B7A58))
            case .planned: return (String(format: L("promotions.statusFrom"), PromotionFormat.day(promotion.start)), Color(hex: 0xE6EFFB), Color(hex: 0x2F6FBF))
            case .finished: return (L("promotions.statusFinished"), Color(hex: 0xF1F3F5), Color(hex: 0x7B848D))
            }
        }()
        return Text(title).font(.system(size: 11, weight: .semibold)).foregroundColor(text)
            .padding(.horizontal, 8).padding(.vertical, 3).background(Capsule().fill(fill)).fixedSize()
    }
}

enum PromotionFormat {
    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }
    /// "24 декабря".
    static func day(_ date: Date) -> String { date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.wide)) }
    /// "1–30 ноября", "24 декабря – 5 января", with the year when it isn't this one.
    static func range(_ start: Date, _ end: Date, year: Bool = false) -> String {
        let calendar = BookingCalendar.calendar
        let thisYear = calendar.component(.year, from: Date())
        let showYear = year || calendar.component(.year, from: end) != thisYear
        let style = BookingCalendar.formatStyle.locale(locale)
        if calendar.isDate(start, equalTo: end, toGranularity: .month) {
            let tail = showYear ? end.formatted(style.day().month(.wide).year()) : end.formatted(style.day().month(.wide))
            if calendar.isDate(start, inSameDayAs: end) { return tail }
            return "\(calendar.component(.day, from: start))–\(tail)"
        }
        let head = start.formatted(style.day().month(.wide))
        return "\(head) – \(showYear ? end.formatted(style.day().month(.wide).year()) : end.formatted(style.day().month(.wide)))"
    }
}

/// "Новая акция" / "Акция": name, discount, period and audience; editing adds "Завершить" and "Удалить".
struct PromotionEditor: View {
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var subscription: SubscriptionStore
    @EnvironmentObject private var router: AppRouter
    @State private var isPaywallPresented = false
    @Environment(\.dismiss) private var dismiss
    let promotion: Promotion?
    @ObservedObject var viewModel: PromotionsViewModel
    @State private var name: String
    @State private var isPercent: Bool
    @State private var percent: Int?
    @State private var amountText: String
    @State private var start: Date
    @State private var end: Date
    @State private var picking = false
    @State private var confirmStop = false
    @State private var confirmDelete = false
    @State private var saveFailed = false

    init(promotion: Promotion?, viewModel: PromotionsViewModel) {
        self.promotion = promotion
        self.viewModel = viewModel
        _name = State(initialValue: promotion?.name ?? "")
        _isPercent = State(initialValue: promotion?.kind != "amount")
        _percent = State(initialValue: promotion?.kind == "percent" ? promotion?.value : 15)
        _amountText = State(initialValue: promotion?.kind == "amount" ? DiscountValueEditor.grouped(String((promotion?.value ?? 0) / 100)) : "")
        let today = BookingCalendar.calendar.startOfDay(for: Date())
        _start = State(initialValue: promotion?.start ?? today)
        _end = State(initialValue: promotion?.end ?? BookingCalendar.calendar.date(byAdding: .day, value: 29, to: today) ?? today)
    }

    private var input: PromotionInput? {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let value: Int
        if isPercent {
            guard let percent, (1...100).contains(percent) else { return nil }
            value = percent
        } else {
            guard let amount = DiscountValueEditor.amount(amountText), amount > 0, amount <= 10_000_000 else { return nil }
            value = amount * 100
        }
        return PromotionInput(name: title, kind: isPercent ? "percent" : "amount", value: value,
                              startsOn: Promotion.day(start), endsOn: Promotion.day(end))
    }
    private var days: Int { (BookingCalendar.calendar.dateComponents([.day], from: start, to: end).day ?? 0) + 1 }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    title(L("promotions.name"))
                    TextField(L("promotions.namePlaceholder"), text: $name)
                        .font(.system(size: 16, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.cardBackground))
                        .accessibilityIdentifier("promotion-name")
                    title(L("promotions.discount")).padding(.top, 8)
                    DiscountValueEditor(isPercent: $isPercent, percent: $percent, amountText: $amountText)
                        .padding(16)
                        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
                    title(L("promotions.period")).padding(.top, 8)
                    Button { picking = true } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "calendar").foregroundColor(AppColor.brand)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(L("promotions.range")).font(.system(size: 11.5, weight: .medium)).foregroundColor(Color(hex: 0x7B848D))
                                Text(PromotionFormat.range(start, end, year: true)).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                            }
                            Spacer()
                            Text(Plural.days(days)).font(.system(size: 13)).foregroundColor(AppColor.textSecondary)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(AppColor.chevron)
                        }
                        .padding(.horizontal, 16).padding(.vertical, 12)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.cardBackground))
                    }
                    .buttonStyle(.plain)
                    Text(L("promotions.periodHint")).font(.system(size: 12)).foregroundColor(AppColor.textSecondary).padding(.horizontal, 4)
                    title(L("promotions.audience")).padding(.top, 8)
                    VStack(spacing: 0) {
                        HStack {
                            Text(L("promotions.allClients")).font(.system(size: 15, weight: .medium)).foregroundColor(AppColor.ink)
                            Spacer()
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundColor(AppColor.brand)
                        }
                        .padding(.vertical, 13)
                        Rectangle().fill(Color(hex: 0xEEF2F0)).frame(height: 1)
                        HStack {
                            Text(L("promotions.groupsSoon")).font(.system(size: 15)).foregroundColor(Color(hex: 0xB8C0C6))
                            Spacer()
                        }
                        .padding(.vertical, 13)
                    }
                    .padding(.horizontal, 16)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.cardBackground))
                    Text(L("promotions.noStacking") + (promotion == nil ? "" : " " + L("promotions.noRewrite")))
                        .font(.system(size: 12.5)).foregroundColor(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                        .padding(.top, 4)
                    if let promotion {
                        if !promotion.stopped {
                            Button(L("promotions.stop")) { confirmStop = true }
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(AppColor.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 14)
                                .background(Capsule().fill(AppColor.cardBackground))
                                .padding(.top, 12)
                        }
                        Button(L("promotions.delete")) { confirmDelete = true }
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(Color(hex: 0xB0532F))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .disabled(session.isBusy)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.screenBackground.ignoresSafeArea())
            .navigationTitle(L(promotion == nil ? "promotions.new" : "promotions.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(L("promotions.cancel")) { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                PrimaryButton(title: L("promotions.save"), style: input == nil || session.isBusy ? .disabled : .dark) { save() }
                    .padding(.horizontal, 16).padding(.vertical, 12)
                    .background(Color.white)
                    .accessibilityIdentifier("promotion-save")
            }
            .sheet(isPresented: $picking) { PromotionRangePicker(start: $start, end: $end) }
            .alert(L("promotions.stopTitle"), isPresented: $confirmStop) {
                Button(L("promotions.stop"), role: .destructive) { run(banner: "banner.promotionStopped") { await viewModel.stop(promotion!.id) } }
                Button(L("promotions.cancel"), role: .cancel) {}
            } message: { Text(L("promotions.stopBody")) }
            .alert(L("promotions.deleteTitle"), isPresented: $confirmDelete) {
                Button(L("promotions.delete"), role: .destructive) { run(banner: "banner.promotionDeleted") { await viewModel.delete(promotion!.id) } }
                Button(L("promotions.cancel"), role: .cancel) {}
            } message: { Text(L("promotions.deleteBody")) }
            .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
                Button(Strings.Registration.done, role: .cancel) {}
            } message: { Text(session.lastError ?? L("backend.requestFailed")) }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .premiumPaywall(isPresented: $isPaywallPresented, store: subscription) { dismiss(); router.showSubscription() }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink).padding(.horizontal, 4)
    }

    private func save() {
        guard let input else { return }
        if subscription.isLocked { isPaywallPresented = true; return }
        run(banner: "banner.promotionSaved") { await viewModel.save(id: promotion?.id, input) }
    }

    private func run(banner: String, _ action: @escaping () async -> Bool) {
        Task {
            if await action() { dismiss(); SuccessBanner.show(L(banner)) } else { saveFailed = true }
        }
    }
}

/// One calendar for the period: the first tap sets the start, the second the end; the range is highlighted.
struct PromotionRangePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var start: Date
    @Binding var end: Date
    @State private var from: Date
    @State private var to: Date?
    @State private var month: Date

    init(start: Binding<Date>, end: Binding<Date>) {
        _start = start; _end = end
        _from = State(initialValue: start.wrappedValue)
        _to = State(initialValue: end.wrappedValue)
        _month = State(initialValue: BookingCalendar.calendar.dateInterval(of: .month, for: start.wrappedValue)?.start ?? start.wrappedValue)
    }

    private var calendar: Calendar { var calendar = BookingCalendar.calendar; calendar.firstWeekday = 2; return calendar }
    private var cells: [Date?] {
        let first = calendar.dateInterval(of: .month, for: month)?.start ?? month
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        return Array(repeating: nil, count: lead) + (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("promotions.pickTitle")).font(.system(size: 19, weight: .bold)).foregroundColor(AppColor.ink)
            HStack(spacing: 8) {
                field(L("promotions.from"), PromotionFormat.day(from), active: to != nil)
                field(L("promotions.to"), to.map(PromotionFormat.day) ?? "—", active: to == nil)
            }
            HStack {
                Button { shift(-1) } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text(month.formatted(.dateTime.month(.wide).year().locale(PromotionFormat.localeForDisplay)).capitalized)
                    .font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                Spacer()
                Button { shift(1) } label: { Image(systemName: "chevron.right") }
            }
            .padding(.horizontal, 6)
            let symbols = calendar.shortStandaloneWeekdaySymbols
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 4) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(index + 1) % 7]).font(.system(size: 11)).foregroundColor(Color(hex: 0x9AA2AA))
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, date in
                    if let date { dayCell(date) } else { Color.clear.frame(height: 40) }
                }
            }
            Text("\(Plural.days(dayCount)) · \(L("promotions.pickHint"))").font(.system(size: 12)).foregroundColor(AppColor.textSecondary)
            PrimaryButton(title: L("promotions.done"), style: to == nil ? .disabled : .dark) {
                guard let to else { return }
                start = from; end = to; dismiss()
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var dayCount: Int { (calendar.dateComponents([.day], from: from, to: to ?? from).day ?? 0) + 1 }

    private func shift(_ months: Int) { if let next = calendar.date(byAdding: .month, value: months, to: month) { month = next } }

    private func pick(_ date: Date) {
        if to != nil || date < from { from = date; to = nil } else { to = date }
    }

    private func dayCell(_ date: Date) -> some View {
        let edge = calendar.isDate(date, inSameDayAs: from) || (to.map { calendar.isDate(date, inSameDayAs: $0) } ?? false)
        let inside = to.map { date > from && date < $0 } ?? false
        return Button { pick(date) } label: {
            Text("\(calendar.component(.day, from: date))")
                .font(.system(size: 15, weight: edge ? .bold : .regular))
                .foregroundColor(edge ? .white : AppColor.ink)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(
                    RoundedRectangle(cornerRadius: edge ? 12 : 0, style: .continuous)
                        .fill(edge ? AppColor.brand : inside ? AppColor.brandTint : .clear))
        }
        .buttonStyle(.plain)
    }

    private func field(_ title: String, _ value: String, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 11.5, weight: .medium)).foregroundColor(Color(hex: 0x7B848D))
            Text(value).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppColor.screenBackground))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(active ? AppColor.brand : .clear, lineWidth: 1.5))
    }
}

extension PromotionFormat {
    static var localeForDisplay: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }
}
