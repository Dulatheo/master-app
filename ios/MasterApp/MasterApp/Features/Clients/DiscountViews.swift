import SwiftUI

/// The one discount mark used across the app: a price tag in warm orange.
enum DiscountStyle {
    static let fill = Color(hex: 0xFFF1E6)
    static let text = Color(hex: 0xB4531A)
}

/// Price tag icon from the design (16×16 grid).
struct PriceTagShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height) / 16
        var path = Path()
        path.move(to: CGPoint(x: 2.5 * s, y: 8.6 * s))
        path.addLine(to: CGPoint(x: 2.5 * s, y: 3.3 * s))
        path.addQuadCurve(to: CGPoint(x: 3.3 * s, y: 2.5 * s), control: CGPoint(x: 2.5 * s, y: 2.5 * s))
        path.addLine(to: CGPoint(x: 8.6 * s, y: 2.5 * s))
        path.addLine(to: CGPoint(x: 13.6 * s, y: 7.5 * s))
        path.addQuadCurve(to: CGPoint(x: 13.6 * s, y: 9.1 * s), control: CGPoint(x: 14.4 * s, y: 8.3 * s))
        path.addLine(to: CGPoint(x: 9.5 * s, y: 13.2 * s))
        path.addQuadCurve(to: CGPoint(x: 7.9 * s, y: 13.2 * s), control: CGPoint(x: 8.7 * s, y: 14 * s))
        path.closeSubpath()
        return path
    }
}

struct PriceTagIcon: View {
    var size: CGFloat = 11
    var color = DiscountStyle.text
    var body: some View {
        ZStack(alignment: .topLeading) {
            PriceTagShape().stroke(color, style: StrokeStyle(lineWidth: size / 16 * 1.7, lineCap: .round, lineJoin: .round))
            Circle().fill(color).frame(width: size / 8, height: size / 8).offset(x: size * 4.6 / 16, y: size * 4.6 / 16)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// "−10%" / "−2 000 ₸" with the tag icon.
struct DiscountBadge: View {
    let text: String
    var body: some View {
        HStack(spacing: 4) {
            PriceTagIcon()
            Text(text).font(.system(size: 11, weight: .bold)).monospacedDigit().lineLimit(1)
        }
        .foregroundColor(DiscountStyle.text)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(DiscountStyle.fill))
        .fixedSize()
    }
}

/// Percent / amount editor shared by the client's discount and a one-off visit discount.
struct DiscountValueEditor: View {
    @Binding var isPercent: Bool
    @Binding var percent: Int?
    @Binding var amountText: String
    /// Shows "Другое" for a percent outside the presets.
    @State private var otherPercent = false
    @State private var percentText = ""
    var maxAmount: Int? = nil
    var showAmountLabel = true

    static let presets = [5, 10, 15, 20]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $isPercent) {
                Text(L("discount.percentTab")).tag(true)
                Text(L("discount.amountTab")).tag(false)
            }
            .pickerStyle(.segmented)
            if isPercent {
                HStack(spacing: 6) {
                    ForEach(Self.presets, id: \.self) { value in
                        chip("\(value)%", selected: !otherPercent && percent == value) { otherPercent = false; percent = value }
                    }
                    chip(L("discount.other"), selected: otherPercent) { otherPercent = true; percent = nil }
                }
                if otherPercent {
                    field {
                        // Edited as text and cleaned up afterwards: a transforming binding doesn't redraw the field.
                        TextField(L("discount.percentPlaceholder"), text: $percentText)
                            .keyboardType(.numberPad)
                            .onAppear { percentText = percent.map(String.init) ?? "" }
                            .onChange(of: percentText) { text in
                                // Digits only, never above 100%.
                                let value = Int(text.filter(\.isNumber).prefix(3)).map { min($0, 100) }
                                let clean = value.map(String.init) ?? ""
                                if clean != text { percentText = clean }
                                percent = value
                            }
                        Text("%").foregroundColor(AppColor.textSecondary)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if showAmountLabel {
                        Text(L("discount.amountLabel")).font(.system(size: 11.5, weight: .medium)).foregroundColor(Color(hex: 0x7B848D))
                    }
                    field {
                        // "15000" shows as "15 000" while typing.
                        TextField("0", text: $amountText)
                            .keyboardType(.numberPad)
                            .onChange(of: amountText) { text in
                                let clean = Self.grouped(text)
                                if clean != text { amountText = clean }
                            }
                            .monospacedDigit()
                        Text("₸").foregroundColor(AppColor.textSecondary)
                    }
                    if let maxAmount {
                        Text(String(format: L("discount.maxHint"), BookingCalendar.money(maxAmount)))
                            .font(.system(size: 12)).foregroundColor(Color(hex: 0x9AA2AA))
                    }
                }
            }
        }
        .onAppear { if let percent, !Self.presets.contains(percent) { otherPercent = true } }
    }

    /// "15000" → "15 000".
    static func grouped(_ text: String) -> String {
        let digits = String(text.filter(\.isNumber).prefix(8)).replacingOccurrences(of: "^0+", with: "", options: .regularExpression)
        guard let value = Int(digits) else { return "" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.groupingSeparator = " "
        return formatter.string(from: NSNumber(value: value)) ?? digits
    }
    static func amount(_ text: String) -> Int? { Int(text.filter(\.isNumber)) }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .foregroundColor(selected ? .white : AppColor.ink)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(selected ? AppColor.ink : AppColor.screenBackground))
        }
        .buttonStyle(.plain)
    }

    private func field<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack { content() }
            .font(.system(size: 16, weight: .semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppColor.screenBackground))
    }
}

/// "Персональная скидка": create, edit or remove the client's discount.
struct ClientDiscountSheet: View {
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var subscription: SubscriptionStore
    @EnvironmentObject private var router: AppRouter
    @State private var isPaywallPresented = false
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var viewModel: ClientDetailViewModel
    private var client: Client { viewModel.client }
    @State private var isPercent: Bool
    @State private var percent: Int?
    @State private var amountText: String
    @State private var note: String
    @State private var confirmRemove = false
    @State private var saveFailed = false

    init(viewModel: ClientDetailViewModel) {
        self.viewModel = viewModel
        let current = viewModel.client.discount
        _isPercent = State(initialValue: current?.isPercent ?? true)
        _percent = State(initialValue: current?.isPercent == true ? current?.value : 10)
        _amountText = State(initialValue: current?.isPercent == false ? DiscountValueEditor.grouped(String((current?.value ?? 0) / 100)) : "")
        _note = State(initialValue: current?.note ?? "")
    }

    private var draft: ClientDiscount? {
        if isPercent {
            guard let percent, (1...100).contains(percent) else { return nil }
            return ClientDiscount(kind: "percent", value: percent, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        guard let amount = DiscountValueEditor.amount(amountText), amount > 0, amount <= 10_000_000 else { return nil }
        return ClientDiscount(kind: "amount", value: amount * 100, note: note.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("discount.title")).font(.system(size: 19, weight: .bold)).foregroundColor(AppColor.ink)
                    Text(client.name).font(.system(size: 13)).foregroundColor(Color(hex: 0x7B848D))
                }
                DiscountValueEditor(isPercent: $isPercent, percent: $percent, amountText: $amountText)
                    .padding(.top, 18)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("discount.comment")).font(.system(size: 11.5, weight: .medium)).foregroundColor(Color(hex: 0x7B848D))
                    TextField(L("discount.commentPlaceholder"), text: $note)
                        .font(.system(size: 16, weight: .semibold))
                        .textInputAutocapitalization(.sentences)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 11)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.screenBackground))
                .padding(.top, 14)
                Text(L("discount.caption"))
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: 0x7B848D))
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 12)
                HStack(spacing: 8) {
                    sheetButton(L("discount.cancel"), foreground: Color(hex: 0x5B646D), background: AppColor.screenBackground) { dismiss() }
                    sheetButton(L("discount.save"), foreground: .white, background: draft == nil ? Color(hex: 0xA9D8C6) : AppColor.brand) { save(draft) }
                        .disabled(draft == nil || session.isBusy)
                        .accessibilityIdentifier("discount-save")
                }
                .padding(.top, 18)
                if client.discount != nil {
                    Button(L("discount.remove")) { confirmRemove = true }
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color(hex: 0xB0532F))
                        .frame(maxWidth: .infinity)
                        .padding(.top, 14)
                        .disabled(session.isBusy)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .alert(L("discount.removeTitle"), isPresented: $confirmRemove) {
            Button(L("discount.removeYes"), role: .destructive) { save(nil) }
            Button(L("discount.cancel"), role: .cancel) {}
        } message: { Text(L("discount.removeBody")) }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
        .premiumPaywall(isPresented: $isPaywallPresented, store: subscription) { dismiss(); router.showSubscription() }
    }

    private func save(_ discount: ClientDiscount?) {
        if discount != nil && subscription.isLocked { isPaywallPresented = true; return }
        Task {
            if await viewModel.saveDiscount(discount) {
                dismiss()
                SuccessBanner.show(L(discount == nil ? "banner.discountRemoved" : "banner.discountSaved"))
            } else {
                saveFailed = true
            }
        }
    }

    private func sheetButton(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Capsule().fill(background))
        }
        .buttonStyle(.plain)
    }
}

/// "Скидка для визита": the client's discount, none, or a one-off one for this booking only.
struct VisitDiscountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let personal: ClientDiscount?
    /// Promotions running on the visit date.
    var promotions: [Promotion] = []
    let total: Int
    let current: BookingDiscountChoice?
    /// Without Premium the client's own discount and promotions are shown locked and open the paywall.
    var locked = false
    var onLocked: () -> Void = {}
    let onApply: (BookingDiscountChoice?) -> Void

    private enum Option: Hashable { case personal, promotion(UUID), none, custom }
    @State private var option: Option
    @State private var isPercent: Bool
    @State private var percent: Int?
    @State private var amountText: String

    init(personal: ClientDiscount?, promotions: [Promotion] = [], total: Int, current: BookingDiscountChoice?,
         locked: Bool = false, onLocked: @escaping () -> Void = {}, onApply: @escaping (BookingDiscountChoice?) -> Void) {
        self.personal = personal; self.promotions = promotions; self.total = total; self.current = current
        self.locked = locked; self.onLocked = onLocked; self.onApply = onApply
        switch current {
        case .personal: _option = State(initialValue: .personal)
        case .promotion(let promotion): _option = State(initialValue: .promotion(promotion.id))
        case .custom: _option = State(initialValue: .custom)
        case nil: _option = State(initialValue: .none)
        }
        let custom: ClientDiscount? = { if case .custom(let value) = current { return value }; return nil }()
        _isPercent = State(initialValue: custom?.isPercent ?? true)
        _percent = State(initialValue: custom?.isPercent == true ? custom?.value : 10)
        _amountText = State(initialValue: custom?.isPercent == false ? DiscountValueEditor.grouped(String((custom?.value ?? 0) / 100)) : "")
    }

    private var custom: ClientDiscount? {
        if isPercent {
            guard let percent, (1...100).contains(percent) else { return nil }
            return ClientDiscount(kind: "percent", value: percent)
        }
        guard let amount = DiscountValueEditor.amount(amountText), amount > 0, amount <= total else { return nil }
        return ClientDiscount(kind: "amount", value: amount * 100)
    }
    private var tooMuch: Bool { !isPercent && (DiscountValueEditor.amount(amountText) ?? 0) > total }
    private var choice: BookingDiscountChoice?? {
        switch option {
        case .personal: return personal.map { .personal($0) }
        case .promotion(let id): return promotions.first { $0.id == id }.map { .promotion($0) }
        case .none: return .some(nil)
        case .custom: return custom.map { .custom($0) }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("discount.visitTitle")).font(.system(size: 19, weight: .bold)).foregroundColor(AppColor.ink)
                    Text(String(format: L("discount.visitSubtitle"), BookingCalendar.money(total)))
                        .font(.system(size: 13)).foregroundColor(Color(hex: 0x7B848D))
                }
                VStack(spacing: 8) {
                    let best = BookingDiscountChoice.best(personal: personal, promotions: promotions, total: total)
                    ForEach(promotions) { promotion in
                        row(.promotion(promotion.id), title: String(format: L("promotions.option"), promotion.discount.badge),
                            subtitle: String(format: L("promotions.optionHint"), promotion.name, PromotionFormat.day(promotion.end)),
                            amount: "−" + BookingCalendar.money(promotion.discount.amount(of: total)),
                            better: !locked && best == .promotion(promotion) && personal != nil, premium: locked)
                    }
                    if let personal {
                        row(.personal, title: String(format: L("discount.personalOption"), personal.badge),
                            subtitle: personal.note?.isEmpty == false ? personal.note : nil, amount: "−" + BookingCalendar.money(personal.amount(of: total)),
                            premium: locked)
                    }
                    row(.none, title: L("discount.noDiscount"), subtitle: nil, amount: BookingCalendar.money(0))
                    row(.custom, title: L("discount.custom"),
                        subtitle: option == .custom ? nil : L("discount.customHint"),
                        amount: option == .custom ? custom.map { "−" + BookingCalendar.money($0.amount(of: total)) } : nil)
                    if option == .custom {
                        DiscountValueEditor(isPercent: $isPercent, percent: $percent, amountText: $amountText, maxAmount: total, showAmountLabel: false)
                            .padding(.horizontal, 4)
                            .padding(.top, 4)
                        if tooMuch {
                            Text(L("discount.tooMuch")).font(.system(size: 12.5)).foregroundColor(Color(hex: 0xB0532F))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.top, 18)
                HStack(spacing: 8) {
                    button(L("discount.cancel"), foreground: Color(hex: 0x5B646D), background: AppColor.screenBackground) { dismiss() }
                    button(L("discount.apply"), foreground: .white, background: choice == nil ? Color(hex: 0xA9D8C6) : AppColor.brand) {
                        guard let choice else { return }
                        onApply(choice)
                        dismiss()
                    }
                    .disabled(choice == nil)
                    .accessibilityIdentifier("visit-discount-apply")
                }
                .padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private func row(_ value: Option, title: String, subtitle: String?, amount: String?, better: Bool = false, premium: Bool = false) -> some View {
        let selected = option == value
        return Button { if premium { onLocked() } else { option = value } } label: {
            HStack(spacing: 12) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 20))
                    .foregroundColor(selected ? AppColor.brand : Color(hex: 0xC3CBC7))
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                        if better {
                            Text(L("promotions.better")).font(.system(size: 10.5, weight: .bold)).foregroundColor(Color(hex: 0x0B7A58))
                                .padding(.horizontal, 7).padding(.vertical, 2).background(Capsule().fill(AppColor.brandTint))
                        }
                    }
                    if let subtitle { Text(subtitle).font(.system(size: 12.5)).foregroundColor(Color(hex: 0x7B848D)) }
                }
                Spacer(minLength: 8)
                if premium {
                    PremiumBadge()
                } else if let amount {
                    Text(amount).font(.system(size: 14, weight: .semibold)).monospacedDigit()
                        .foregroundColor(value == .none ? Color(hex: 0x7B848D) : DiscountStyle.text)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(selected ? Color(hex: 0xF2FAF6) : AppColor.screenBackground))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(selected ? AppColor.brand : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }

    private func button(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Capsule().fill(background))
        }
        .buttonStyle(.plain)
    }
}
