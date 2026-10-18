import SwiftUI

/// Home's calendar card (design "Главная"): one week with ‹ › and swipe paging;
/// the handle below folds it open into a scrolling month (about five rows high).
/// Picking a day in the month folds it back to that day's week. Paging weeks
/// selects the same weekday in the new week.
struct HomeCalendar: View {
    @Binding var selectedDate: Date
    /// Days with at least one appointment get a dot.
    let markedDays: Set<Date>

    @State private var weekStart: Date
    @State private var expansion: CGFloat = 0
    @State private var dragStartExpansion: CGFloat?
    @State private var handleMoved = false
    @State private var weekDrag: CGFloat = 0
    @State private var pagerWidth: CGFloat = 1
    @State private var isSettling = false
    @State private var monthAnchor: Date
    @State private var visibleMonth: Date

    static let rowHeight: CGFloat = 52
    static let rowSpacing: CGFloat = 4
    private static let monthRows: CGFloat = 5
    private static let expandAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)
    /// A year back and two ahead of the opened month; few rows above the start
    /// keep the lazy stack's first scroll cheap.
    private static let weekRange = -52...104

    private static let selectedText = Color.white
    private static let arrowFill = Color(hex: 0xEEF6F3)
    private static let grabber = Color(hex: 0xDDE5E2)
    private static let faint = Color(hex: 0x9AA2AA)

    init(selectedDate: Binding<Date>, markedDays: Set<Date>) {
        _selectedDate = selectedDate
        self.markedDays = markedDays
        let calendar = Self.calendar
        let week = Self.startOfWeek(selectedDate.wrappedValue, calendar)
        _weekStart = State(initialValue: week)
        _monthAnchor = State(initialValue: week)
        _visibleMonth = State(initialValue: Self.startOfMonth(selectedDate.wrappedValue, calendar))
    }

    static var calendar: Calendar {
        var value = BookingCalendar.calendar
        value.firstWeekday = 2
        return value
    }
    private var calendar: Calendar { Self.calendar }
    private var isMonth: Bool { expansion >= 0.5 }
    private var monthHeight: CGFloat { Self.rowHeight * Self.monthRows + Self.rowSpacing * (Self.monthRows - 1) }
    private var visibleHeight: CGFloat { Self.rowHeight + (monthHeight - Self.rowHeight) * expansion }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(title)
                    .font(.system(size: isMonth ? 17 : 14, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .contentTransition(.opacity)
                Spacer()
                HStack(spacing: 6) {
                    arrow("chevron.left", label: L("home.previousWeek")) { page(by: -7) }
                    arrow("chevron.right", label: L("home.nextWeek")) { page(by: 7) }
                }
                .opacity(1 - expansion)
                .allowsHitTesting(!isMonth)
            }
            .frame(height: 32)
            .padding(.horizontal, 8)
            .padding(.bottom, 8)

            HStack(spacing: Self.rowSpacing) {
                ForEach(ScheduleMocks.weekdaySymbols, id: \.self) { symbol in
                    Text(symbol.uppercased())
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(Self.faint)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.bottom, 4)

            ZStack(alignment: .top) {
                weekPager.opacity(1 - expansion)
                // Built only while open or opening: the long lazy stack is costly to lay out.
                if expansion > 0 || dragStartExpansion != nil {
                    monthScroller
                        .opacity(expansion)
                        .allowsHitTesting(isMonth)
                }
            }
            .frame(height: visibleHeight, alignment: .top)
            .clipped()

            handle
        }
        .padding(.top, 12)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous).fill(AppColor.cardBackground))
        .onChange(of: selectedDate) { date in
            // Picked here or elsewhere: show that day's week.
            let week = Self.startOfWeek(date, calendar)
            if week != weekStart { weekStart = week }
        }
    }

    // MARK: - Header

    private var title: String {
        if isMonth {
            let year = calendar.component(.year, from: visibleMonth)
            let short = shortMonth(visibleMonth)
            let code = locale.language.languageCode?.identifier ?? locale.identifier
            return code.hasPrefix("ru") ? "\(short) \(year) г." : "\(short) \(year)"
        }
        let end = calendar.date(byAdding: .day, value: 6, to: weekStart) ?? weekStart
        let endText = end.formatted(style.day().month(.wide))
        if calendar.isDate(weekStart, equalTo: end, toGranularity: .month) {
            return "\(calendar.component(.day, from: weekStart)) — \(endText)"
        }
        return "\(weekStart.formatted(style.day().month(.wide))) — \(endText)"
    }

    private func arrow(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColor.brand)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Self.arrowFill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(isSettling)
    }

    // MARK: - Week

    /// The previous, shown and next weeks side by side; the strip follows the finger.
    private var weekPager: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                ForEach([-7, 0, 7], id: \.self) { offset in
                    weekRow(calendar.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart, monthContext: false)
                        .frame(width: proxy.size.width)
                }
            }
            .offset(x: -proxy.size.width + weekDrag)
            .onAppear { pagerWidth = proxy.size.width }
            .onChange(of: proxy.size.width) { pagerWidth = $0 }
        }
        .frame(height: Self.rowHeight)
        .clipped()
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    guard !isSettling, abs(value.translation.width) > abs(value.translation.height) else { return }
                    weekDrag = min(max(value.translation.width, -pagerWidth), pagerWidth)
                }
                .onEnded { value in
                    guard !isSettling else { return }
                    let threshold = pagerWidth * 0.25
                    if value.translation.width <= -threshold { page(by: 7) }
                    else if value.translation.width >= threshold { page(by: -7) }
                    else { withAnimation(.easeOut(duration: 0.2)) { weekDrag = 0 } }
                }
        )
    }

    private func page(by days: Int) {
        guard !isSettling else { return }
        isSettling = true
        withAnimation(.easeOut(duration: 0.22)) { weekDrag = days > 0 ? -pagerWidth : pagerWidth }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                weekStart = calendar.date(byAdding: .day, value: days, to: weekStart) ?? weekStart
                selectedDate = calendar.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
                weekDrag = 0
            }
            isSettling = false
        }
    }

    private func weekRow(_ start: Date, monthContext: Bool) -> some View {
        HStack(spacing: Self.rowSpacing) {
            ForEach(0..<7, id: \.self) { index in
                dayCell(calendar.date(byAdding: .day, value: index, to: start) ?? start, monthContext: monthContext)
            }
        }
        .frame(height: Self.rowHeight)
    }

    // MARK: - Month

    /// A long run of weeks on the same white surface. The month in view sets the title.
    private var monthScroller: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: Self.rowSpacing) {
                    ForEach(Self.weekRange, id: \.self) { offset in
                        let start = calendar.date(byAdding: .weekOfYear, value: offset, to: monthAnchor) ?? monthAnchor
                        weekRow(start, monthContext: true)
                            .id(offset)
                            .background(GeometryReader { geometry in
                                Color.clear.preference(key: WeekPositions.self,
                                                       value: [offset: geometry.frame(in: .named("homeMonth")).minY])
                            })
                    }
                }
            }
            .coordinateSpace(name: "homeMonth")
            .frame(height: monthHeight)
            .onAppear { proxy.scrollTo(0, anchor: .top) }
            .onChange(of: monthAnchor) { _ in proxy.scrollTo(0, anchor: .top) }
            .onPreferenceChange(WeekPositions.self) { positions in
                // The month owning the middle of the row nearest the top.
                guard let top = positions.filter({ $0.value > -Self.rowHeight / 2 }).min(by: { $0.value < $1.value })?.key,
                      let start = calendar.date(byAdding: .weekOfYear, value: top, to: monthAnchor),
                      let middle = calendar.date(byAdding: .day, value: 6, to: start) else { return }
                let month = Self.startOfMonth(middle, calendar)
                if month != visibleMonth { visibleMonth = month }
            }
        }
    }

    // MARK: - Day

    private func dayCell(_ date: Date, monthContext: Bool) -> some View {
        let selected = calendar.isDate(date, inSameDayAs: selectedDate)
        let today = calendar.isDateInToday(date)
        let marked = markedDays.contains(calendar.startOfDay(for: date))
        let dayNumber = calendar.component(.day, from: date)
        let monthStart = dayNumber == 1
        return Button {
            select(date, fromMonth: monthContext)
        } label: {
            VStack(spacing: 1) {
                if monthStart && !selected {
                    Text(shortMonth(date))
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(AppColor.ink)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("\(dayNumber)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppColor.ink)
                        .frame(height: 20)
                } else {
                    Text("\(dayNumber)")
                        .font(.system(size: 15, weight: selected ? .bold : .semibold))
                        .foregroundColor(selected ? Self.selectedText : AppColor.ink)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(selected ? AppColor.brand : .clear))
                        .overlay(Circle().strokeBorder(AppColor.brand, lineWidth: today && !selected ? 1.5 : 0))
                    Circle()
                        .fill(marked ? AppColor.brand : .clear)
                        .frame(width: 4, height: 4)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(date.formatted(style.weekday(.wide).day().month(.wide)))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// Standalone short month name: "ноябрь" → "Нояб.".
    private func shortMonth(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "LLL"
        let raw = formatter.string(from: date).trimmingCharacters(in: .whitespaces)
        guard let first = raw.first else { return "" }
        return String(first).uppercased(with: locale) + raw.dropFirst()
    }

    private func select(_ date: Date, fromMonth: Bool) {
        selectedDate = calendar.startOfDay(for: date)
        weekStart = Self.startOfWeek(date, calendar)
        if fromMonth { withAnimation(Self.expandAnimation) { expansion = 0 } }
    }

    // MARK: - Handle

    private var handle: some View {
        VStack(spacing: 2) {
            Capsule().fill(Self.grabber).frame(width: 38, height: 4)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(Self.faint)
                .rotationEffect(.degrees(180 * expansion))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .highPriorityGesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartExpansion == nil {
                        dragStartExpansion = expansion
                        handleMoved = false
                        if expansion < 0.5 { prepareMonth() }
                    }
                    if hypot(value.translation.width, value.translation.height) >= 8 { handleMoved = true }
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        expansion = min(max((dragStartExpansion ?? 0) + value.translation.height / (monthHeight - Self.rowHeight), 0), 1)
                    }
                }
                .onEnded { value in
                    let start = dragStartExpansion ?? expansion
                    let tap = !handleMoved
                    dragStartExpansion = nil
                    handleMoved = false
                    let open = tap ? start < 0.5
                        : (start + value.predictedEndTranslation.height / (monthHeight - Self.rowHeight)) >= 0.5
                    setMonth(open)
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMonth ? Strings.Schedule.week : Strings.Schedule.month)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { setMonth(!isMonth) }
    }

    private func setMonth(_ open: Bool) {
        if open && expansion < 0.5 { prepareMonth() }
        withAnimation(Self.expandAnimation) { expansion = open ? 1 : 0 }
    }

    /// Opens on the selected day's month, starting from its first week.
    private func prepareMonth() {
        let month = Self.startOfMonth(selectedDate, calendar)
        visibleMonth = month
        monthAnchor = Self.startOfWeek(month, calendar)
    }

    // MARK: - Dates

    private var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }
    private var style: Date.FormatStyle { BookingCalendar.formatStyle.locale(locale) }

    static func startOfWeek(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)) ?? date
    }
    static func startOfMonth(_ date: Date, _ calendar: Calendar) -> Date {
        calendar.date(from: calendar.dateComponents([.year, .month], from: date)) ?? date
    }
}

private struct WeekPositions: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]
    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
