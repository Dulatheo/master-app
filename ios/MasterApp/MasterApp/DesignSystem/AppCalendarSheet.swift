import SwiftUI

/// Shared date picker for app forms. Selection is a draft until confirmed;
/// callers may restrict the date range without coupling the calendar to a screen.
struct AppCalendarSheet: View {
    let title: String
    let minimumDate: Date?
    let maximumDate: Date?
    let onSelect: (Date) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedDay: Date
    @State private var displayedMonth: Date
    private let calendar: Calendar

    init(
        title: String = Strings.CalendarPicker.title,
        selectedDate: Date,
        minimumDate: Date? = nil,
        maximumDate: Date? = nil,
        onSelect: @escaping (Date) -> Void
    ) {
        var calendar = BookingCalendar.calendar
        calendar.firstWeekday = 2
        self.calendar = calendar
        self.title = title
        self.minimumDate = minimumDate.map { calendar.startOfDay(for: $0) }
        self.maximumDate = maximumDate.map { calendar.startOfDay(for: $0) }
        self.onSelect = onSelect
        var initial = calendar.startOfDay(for: selectedDate)
        if let minimumDate = self.minimumDate { initial = max(initial, minimumDate) }
        if let maximumDate = self.maximumDate { initial = min(initial, maximumDate) }
        _selectedDay = State(initialValue: initial)
        _displayedMonth = State(initialValue: calendar.dateInterval(of: .month, for: initial)?.start ?? initial)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(AppFont.sheetTitle)
                    .foregroundColor(AppColor.ink)
                Spacer()
                Button {
                    select(Date())
                } label: {
                    Text(Strings.CalendarPicker.today)
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 12)
                        .frame(height: 32)
                        .background(AppColor.brandTint)
                        .clipShape(Capsule())
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .disabled(!isAllowed(Date()))
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppColor.textSecondary)
                        .frame(width: 32, height: 32)
                        .background(AppColor.screenBackground)
                        .clipShape(Circle())
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(Strings.CalendarPicker.cancel)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, 20)
            .padding(.bottom, 12)

            // Scrolling is only needed on short screens or with larger text.
            ScrollView {
                VStack(spacing: 12) {
                    monthHeader
                    weekdayHeader
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 4) {
                        ForEach(visibleDates, id: \.self) { date in dayCell(date) }
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, 12)
            }

            PrimaryButton(title: Strings.CalendarPicker.confirm, style: .brand) {
                onSelect(selectedDay)
                dismiss()
            }
            .disabled(!isAllowed(selectedDay))
            .padding(.horizontal, Spacing.lg)
            .padding(.top, 8)
            .padding(.bottom, Spacing.lg)
        }
        .buttonStyle(.plain)
        .background(AppColor.cardBackground)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .appSheetStyle(height: AppSheetHeight.calendarPicker)
    }

    private var monthHeader: some View {
        HStack {
            Text(displayedMonth.formatted(BookingCalendar.formatStyle.month(.wide).year()))
                .font(.system(size: 17, weight: .bold))
                .foregroundColor(AppColor.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            monthButton(-1)
            monthButton(1)
        }
    }

    private func monthButton(_ offset: Int) -> some View {
        Button {
            if let month = calendar.date(byAdding: .month, value: offset, to: displayedMonth) {
                displayedMonth = month
            }
        } label: {
            Image(systemName: offset < 0 ? "chevron.left" : "chevron.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(canMoveMonth(by: offset) ? AppColor.ink : AppColor.textMuted.opacity(0.4))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .disabled(!canMoveMonth(by: offset))
        .accessibilityLabel(offset < 0 ? Strings.CalendarPicker.previousMonth : Strings.CalendarPicker.nextMonth)
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            ForEach(0..<7, id: \.self) { index in
                let symbolIndex = (calendar.firstWeekday - 1 + index) % 7
                Text(calendar.shortStandaloneWeekdaySymbols[symbolIndex])
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel(calendar.standaloneWeekdaySymbols[symbolIndex])
            }
        }
    }

    private func dayCell(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDay)
        let isToday = calendar.isDateInToday(date)
        let isCurrentMonth = calendar.isDate(date, equalTo: displayedMonth, toGranularity: .month)
        let allowed = isAllowed(date)
        return Button { select(date) } label: {
            Text(date.formatted(BookingCalendar.formatStyle.day()))
                .font(.system(size: 14, weight: isSelected || isToday ? .bold : .medium))
                .foregroundColor(isSelected ? .white : (isCurrentMonth ? AppColor.ink : AppColor.textMuted))
                .frame(maxWidth: .infinity)
                .frame(height: 40)
                .background(isSelected ? AppColor.brand : Color.clear)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(isToday && !isSelected ? AppColor.brand : Color.clear, lineWidth: 1)
                }
                .opacity(allowed ? 1 : 0.3)
                .contentShape(Rectangle())
        }
        .disabled(!allowed)
        .accessibilityLabel(BookingCalendar.display(date, date: .complete, time: .omitted))
        .accessibilityValue(isToday ? Strings.CalendarPicker.today : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    /// Always six weeks so changing months does not resize the sheet.
    private var visibleDates: [Date] {
        let weekday = calendar.component(.weekday, from: displayedMonth)
        let leadingDays = (weekday - calendar.firstWeekday + 7) % 7
        guard let start = calendar.date(byAdding: .day, value: -leadingDays, to: displayedMonth) else { return [] }
        return (0..<42).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func isAllowed(_ date: Date) -> Bool {
        let day = calendar.startOfDay(for: date)
        return (minimumDate.map { day >= $0 } ?? true)
            && (maximumDate.map { day <= $0 } ?? true)
    }

    private func canMoveMonth(by offset: Int) -> Bool {
        guard let month = calendar.date(byAdding: .month, value: offset, to: displayedMonth),
              let interval = calendar.dateInterval(of: .month, for: month) else { return false }
        return (minimumDate.map { interval.end > $0 } ?? true)
            && (maximumDate.map { interval.start <= $0 } ?? true)
    }

    private func select(_ date: Date) {
        guard isAllowed(date) else { return }
        selectedDay = calendar.startOfDay(for: date)
        displayedMonth = calendar.dateInterval(of: .month, for: date)?.start ?? selectedDay
    }
}

#Preview {
    AppCalendarSheet(selectedDate: Date(), minimumDate: Date()) { _ in }
}
