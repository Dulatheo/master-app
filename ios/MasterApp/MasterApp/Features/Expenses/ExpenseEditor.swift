import SwiftUI

/// "Новый расход" / "Расход": amount, category, date, note and "Повторять каждый месяц".
/// Editing adds "Удалить" and, for a running monthly expense, "Больше не повторять".
struct ExpenseEditor: View {
    @EnvironmentObject private var session: AuthSession
    @Environment(\.dismiss) private var dismiss
    let expense: Expense?
    @ObservedObject var viewModel: ExpensesViewModel
    @State private var digits: String
    @State private var category: ExpenseCategory?
    @State private var day: String
    @State private var note: String
    @State private var repeats: Bool
    @State private var saving = false
    @State private var picking = false
    @State private var confirmStop = false
    @State private var confirmDelete = false
    @State private var failed = false
    @FocusState private var amountFocused: Bool

    private static let maximum = 10_000_000

    init(expense: Expense?, viewModel: ExpensesViewModel) {
        self.expense = expense
        self.viewModel = viewModel
        _digits = State(initialValue: expense.map { String($0.amountMinor / 100) } ?? "")
        _category = State(initialValue: expense?.category)
        _day = State(initialValue: expense?.spentOn ?? viewModel.today)
        _note = State(initialValue: expense?.note ?? "")
        _repeats = State(initialValue: expense.map { $0.repeatMonthly && !$0.isStopped } ?? false)
    }

    private var amount: Int? { Int(digits) }
    private var amountError: String? {
        guard let amount else { return nil }
        if amount > Self.maximum { return Strings.Expenses.tooMuch }
        if amount == 0 { return Strings.Expenses.zero }
        return nil
    }
    /// A monthly expense never becomes a one-off here: switching it off keeps it stopped, so past months stay.
    private var repeatMode: String {
        if repeats { return "monthly" }
        return expense?.repeatMonthly == true ? "stopped" : "none"
    }
    private var input: ExpenseInput? {
        guard let amount, amountError == nil, let category else { return nil }
        return ExpenseInput(amountMinor: amount * 100, category: category, spentOn: day,
                            note: note.trimmingCharacters(in: .whitespacesAndNewlines), repeat: repeatMode)
    }
    private var today: String { viewModel.today }
    private var locked: Bool { saving || session.isBusy }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let expense, expense.repeatMonthly { repeatNotice(expense) }
                amountCard
                Text(Strings.Expenses.category).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink).padding(.top, 6)
                FlowLayout(spacing: 8, lineSpacing: 8) {
                    ForEach(ExpenseCategory.allCases) { chip($0) }
                }
                dateRow
                noteRow
                repeatRow
                actions
            }
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 20)
            .disabled(locked)
            .opacity(saving ? 0.6 : 1)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color.white.ignoresSafeArea())
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if amountFocused {
                saveButton.padding(.horizontal, 18).padding(.vertical, 10).background(Color.white)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .interactiveDismissDisabled(saving)
        .onAppear { if expense == nil { amountFocused = true } }
        .sheet(isPresented: $picking) { ExpenseDatePicker(day: $day, today: today) }
        .alert(Strings.Expenses.stopTitle, isPresented: $confirmStop) {
            Button(Strings.Expenses.stopConfirm) { run(Strings.Expenses.bannerStopped) { await viewModel.stop(expense!.id) } }
            Button(Strings.Expenses.cancel, role: .cancel) {}
        } message: { Text(Strings.Expenses.stopBody(name: expense?.name ?? "")) }
        .alert(expense?.repeatMonthly == true ? Strings.Expenses.deleteAllTitle : Strings.Expenses.deleteTitle, isPresented: $confirmDelete) {
            Button(expense?.repeatMonthly == true ? Strings.Expenses.deleteAll : Strings.Expenses.delete, role: .destructive) {
                run(Strings.Expenses.bannerDeleted) { await viewModel.delete(expense!.id) }
            }
            Button(Strings.Expenses.cancel, role: .cancel) {}
        } message: { Text(deleteMessage) }
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var deleteMessage: String {
        guard let expense else { return "" }
        if expense.repeatMonthly { return Strings.Expenses.deleteAllBody(name: expense.name) }
        return "\(ExpenseFormat.money(expense.amountMinor)) · \(expense.category.title), \(ExpenseFormat.day(expense.occursOn))"
    }

    // MARK: Parts

    private var header: some View {
        HStack {
            Text(expense == nil ? Strings.Expenses.new : Strings.Expenses.edit).font(.system(size: 24, weight: .bold)).foregroundColor(AppColor.ink)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(AppColor.textSecondary)
                    .frame(width: 36, height: 36).background(Circle().fill(AppColor.screenBackground))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.Expenses.close)
        }
    }

    private func repeatNotice(_ expense: Expense) -> some View {
        let stopped = expense.isStopped && !repeats
        return Label(stopped ? Strings.Expenses.stoppedSince(day: ExpenseFormat.day(expense.stoppedOn ?? today)) : Strings.Expenses.allMonths,
                     systemImage: stopped ? "pause.circle" : "arrow.triangle.2.circlepath")
            .font(.system(size: 14, weight: .semibold))
            .foregroundColor(stopped ? AppColor.textSecondary : AppColor.brandDark)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(stopped ? AppColor.screenBackground : AppColor.brandTint))
    }

    private var amountCard: some View {
        let error = amountError
        let color = error == nil ? AppColor.ink : AppColor.destructive
        return VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 2) {
                Text(Strings.Expenses.amount).font(.system(size: 13)).foregroundColor(error == nil ? AppColor.textSecondary : AppColor.destructive)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    TextField("0", text: Binding(
                        get: { ExpenseFormat.grouped(digits) },
                        set: { value in
                            let clean = String(value.filter(\.isNumber).drop { $0 == "0" }.prefix(9))
                            digits = clean.isEmpty && value.contains("0") ? "0" : clean
                        }))
                        .keyboardType(.numberPad)
                        .focused($amountFocused)
                        .font(.system(size: 44, weight: .heavy))
                        .monospacedDigit()
                        .foregroundColor(color)
                        .fixedSize()
                        .accessibilityIdentifier("expense-amount")
                    Text("₸").font(.system(size: 44, weight: .heavy)).foregroundColor(error == nil ? AppColor.textMuted : AppColor.destructive)
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).fill(AppColor.screenBackground))
            .overlay(RoundedRectangle(cornerRadius: Radius.card, style: .continuous).strokeBorder(error == nil ? .clear : AppColor.destructive, lineWidth: 1.5))
            .contentShape(Rectangle())
            .onTapGesture { amountFocused = true }
            if let error {
                Text(error).font(.system(size: 13.5, weight: .medium)).foregroundColor(AppColor.destructive).padding(.horizontal, 8)
            }
        }
    }

    private func chip(_ option: ExpenseCategory) -> some View {
        let selected = category == option
        return Button { category = option } label: {
            HStack(spacing: 8) {
                Image(systemName: option.symbol).font(.system(size: 14, weight: .semibold)).foregroundColor(option.foreground)
                Text(option.title).font(.system(size: 15, weight: .semibold)).foregroundColor(selected ? option.text : AppColor.ink)
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Capsule().fill(selected ? option.fill : AppColor.screenBackground))
            .overlay(Capsule().strokeBorder(selected ? option.foreground : .clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var dateRow: some View {
        Button { amountFocused = false; picking = true } label: {
            field(icon: "calendar", title: Strings.Expenses.date) {
                Text(repeats ? Strings.Expenses.dateMonthly(day: ExpenseFormat.day(day)) : ExpenseFormat.dateRow(day, today: today))
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
            } trailing: {
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.chevron)
            }
        }
        .buttonStyle(.plain)
        .padding(.top, 6)
    }

    private var noteRow: some View {
        field(icon: "doc.text", title: Strings.Expenses.note) {
            TextField(Strings.Expenses.notePlaceholder, text: Binding(get: { note }, set: { note = String($0.prefix(200)) }))
                .font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
        } trailing: {
            Text("\(note.count)/200").font(.system(size: 13)).monospacedDigit().foregroundColor(AppColor.textMuted)
        }
    }

    private var repeatRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 14) {
                iconBox("arrow.triangle.2.circlepath")
                Toggle(Strings.Expenses.repeat, isOn: $repeats)
                    .font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
                    .tint(AppColor.brand)
            }
            Text(repeatHint).font(.system(size: 13.5)).foregroundColor(AppColor.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, 58)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(AppColor.screenBackground))
    }

    private var repeatHint: String {
        guard let expense, expense.repeatMonthly else { return Strings.Expenses.repeatHint }
        if !repeats { return Strings.Expenses.resumeHint }
        return Strings.Expenses.nextTime(day: ExpenseFormat.day(ExpenseFormat.nextOccurrence(spentOn: day, today: today)))
    }

    @ViewBuilder private var actions: some View {
        // While the amount is typed, the same button sits above the keyboard instead.
        if !amountFocused { saveButton.padding(.top, 6) }
        if let expense {
            if expense.repeatMonthly && !expense.isStopped {
                HStack(spacing: 10) {
                    softButton(Strings.Expenses.stop, color: AppColor.ink, fill: AppColor.screenBackground) { confirmStop = true }
                    softButton(Strings.Expenses.delete, color: AppColor.destructive, fill: AppColor.destructive.opacity(0.12)) { confirmDelete = true }
                }
            } else {
                softButton(expense.repeatMonthly ? Strings.Expenses.delete : Strings.Expenses.deleteExpense,
                           color: AppColor.destructive, fill: AppColor.destructive.opacity(0.12)) { confirmDelete = true }
            }
        }
    }

    private var saveButton: some View {
        Button { save() } label: {
            HStack(spacing: 8) {
                if saving { ProgressView().tint(.white) }
                Text(saving ? Strings.Expenses.saving : Strings.Expenses.save)
            }
        }
        .buttonStyle(AppButtonStyle(variant: .brand))
        .disabled(input == nil || locked)
        .accessibilityIdentifier("expense-save")
    }

    private func softButton(_ title: String, color: Color, fill: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.system(size: 15.5, weight: .semibold)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).padding(.vertical, 15)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(.plain)
    }

    private func iconBox(_ symbol: String) -> some View {
        Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).foregroundColor(AppColor.brand)
            .frame(width: 44, height: 44)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white))
    }

    private func field<Content: View, Trailing: View>(icon: String, title: String, @ViewBuilder content: () -> Content,
                                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 14) {
            iconBox(icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13)).foregroundColor(AppColor.textSecondary)
                content()
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(AppColor.screenBackground))
    }

    // MARK: Saving

    private func save() {
        guard let input else { return }
        let banner = expense == nil ? Strings.Expenses.added(amount: ExpenseFormat.money(input.amountMinor)) : Strings.Expenses.bannerSaved
        amountFocused = false
        run(banner) { await viewModel.save(id: expense?.id, input) }
    }

    private func run(_ banner: String, _ action: @escaping () async -> Bool) {
        saving = true
        Task {
            let done = await action()
            saving = false
            if done { dismiss(); SuccessBanner.show(banner) } else { failed = true }
        }
    }
}

/// "Дата расхода": today, yesterday, the day before, or a day of the calendar. Future days are off.
struct ExpenseDatePicker: View {
    @Environment(\.dismiss) private var dismiss
    @Binding var day: String
    let today: String
    @State private var picked: String
    @State private var month: String

    init(day: Binding<String>, today: String) {
        _day = day
        self.today = today
        _picked = State(initialValue: day.wrappedValue)
        _month = State(initialValue: String(day.wrappedValue.prefix(7)))
    }

    private var calendar: Calendar { var calendar = BookingCalendar.calendar; calendar.firstWeekday = 2; return calendar }
    private var cells: [String?] {
        guard let first = BackendDate.parseDay(month + "-01") else { return [] }
        let lead = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: first)?.count ?? 30
        return Array(repeating: nil, count: lead) + (0..<count).compactMap { offset in
            calendar.date(byAdding: .day, value: offset, to: first).map(BackendDate.day)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(Strings.Expenses.pickDate).font(.system(size: 24, weight: .bold)).foregroundColor(AppColor.ink)
            HStack(spacing: 8) {
                quick(today, Strings.Expenses.todayDate(day: number(today)))
                quick(ExpenseFormat.shift(today, days: -1), Strings.Expenses.yesterdayDate(day: number(ExpenseFormat.shift(today, days: -1))))
                quick(ExpenseFormat.shift(today, days: -2), ExpenseFormat.day(ExpenseFormat.shift(today, days: -2)))
            }
            HStack {
                Button { month = ExpenseFormat.shift(month: month, by: -1) } label: {
                    Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).foregroundColor(AppColor.ink)
                        .frame(width: 38, height: 38).background(Circle().fill(AppColor.screenBackground))
                }
                .accessibilityLabel(Strings.Expenses.previousMonth)
                Spacer()
                Text(ExpenseFormat.month(month)).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
                Spacer()
                let canForward = month < String(today.prefix(7))
                Button { month = ExpenseFormat.shift(month: month, by: 1) } label: {
                    Image(systemName: "chevron.right").font(.system(size: 15, weight: .semibold))
                        .foregroundColor(canForward ? AppColor.ink : AppColor.chevron).frame(width: 38, height: 38)
                }
                .disabled(!canForward)
                .accessibilityLabel(Strings.Expenses.nextMonth)
            }
            .buttonStyle(.plain)
            let symbols = calendar.shortStandaloneWeekdaySymbols
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 6) {
                ForEach(0..<7, id: \.self) { index in
                    Text(symbols[(index + 1) % 7].capitalized).font(.system(size: 13)).foregroundColor(AppColor.textMuted)
                }
                ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                    if let cell { dayCell(cell) } else { Color.clear.frame(height: 42) }
                }
            }
            Spacer(minLength: 0)
            PrimaryButton(title: Strings.Expenses.done) { day = picked; dismiss() }
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 20)
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private func number(_ day: String) -> String { String(Int(day.suffix(2)) ?? 0) }

    private func quick(_ option: String, _ title: String) -> some View {
        let selected = picked == option
        return Button { picked = option; month = String(option.prefix(7)) } label: {
            Text(title).font(.system(size: 15, weight: .semibold)).foregroundColor(selected ? .white : AppColor.ink).lineLimit(1)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Capsule().fill(selected ? AppColor.ink : AppColor.screenBackground))
        }
        .buttonStyle(.plain)
    }

    private func dayCell(_ cell: String) -> some View {
        let selected = cell == picked
        let future = cell > today
        return Button { picked = cell } label: {
            Text(number(cell))
                .font(.system(size: 17, weight: selected ? .bold : .regular))
                .foregroundColor(selected ? .white : future ? AppColor.disabledText : AppColor.ink)
                .frame(width: 42, height: 42)
                .background(Circle().fill(selected ? AppColor.brand : .clear))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
        .disabled(future)
    }
}
