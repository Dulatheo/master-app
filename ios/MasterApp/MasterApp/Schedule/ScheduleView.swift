import SwiftUI

/// Week/month calendar with the selected day's appointment list. Only
/// "today" has mock entries (see `ScheduleMocks`) -- any other selected
/// day shows the empty state, which is honest about the mock's scope
/// rather than fabricating a full month of fake bookings.
struct ScheduleView: View {
    @EnvironmentObject private var appState: AppState
    @State private var calendarExpansion: CGFloat = 0
    @State private var dragStartExpansion: CGFloat?
    @State private var isDraggingCalendar = false
    @State private var selectedDate = Date()

    /// Live-follow offsets for the paging gesture on `calendarGrid` --
    /// horizontal while collapsed (swipe = previous/next week), vertical
    /// while expanded (swipe = previous/next month). Only one is ever
    /// non-zero at a time; both snap back to 0 once the gesture ends.
    @State private var weekDragOffset: CGFloat = 0
    @State private var monthDragOffset: CGFloat = 0

    private static let expandAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)
    private static let calendarRowHeight: CGFloat = 48
    private static let calendarRowSpacing: CGFloat = 6
    private static let weekSwipeThreshold: CGFloat = 50
    private static let monthSwipeThreshold: CGFloat = 60

    private var calendar: Calendar {
        var cal = Calendar.current
        cal.firstWeekday = 2 // Monday
        return cal
    }

    private var isSelectedToday: Bool {
        calendar.isDate(selectedDate, inSameDayAs: Date())
    }

    private var isMonthMode: Bool {
        calendarExpansion >= 0.5
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                calendarCard
                    .padding(.top, 14)

                selectedDaySummary
                    .padding(.top, 18)
                    .padding(.bottom, 10)

                if isSelectedToday {
                    VStack(spacing: 8) {
                        ForEach(ScheduleMocks.todayEntries) { entry in
                            entryRow(entry)
                        }
                    }
                } else {
                    emptyState
                }

                actionRow
                    .padding(.top, 14)

                Text(Strings.Schedule.cancelDay)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(AppColor.textMuted)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDisabled(isDraggingCalendar)
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text(Strings.Schedule.title)
                .font(AppFont.listTitle)
                .foregroundColor(AppColor.ink)
            Spacer()
            modeToggle
        }
    }

    private var modeToggle: some View {
        HStack(spacing: 2) {
            segmentButton(title: Strings.Schedule.week, isSelected: !isMonthMode) { setMonthMode(false) }
            segmentButton(title: Strings.Schedule.month, isSelected: isMonthMode) { setMonthMode(true) }
        }
        .padding(4)
        .background(AppColor.screenBackground)
        .clipShape(Capsule())
    }

    private func segmentButton(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(isSelected ? .white : AppColor.textSecondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(isSelected ? AppColor.brand : Color.clear)
                .clipShape(Capsule())
        }
    }

    private func setMonthMode(_ value: Bool) {
        withAnimation(Self.expandAnimation) {
            calendarExpansion = value ? 1 : 0
        }
    }

    /// Drag handle at the bottom of the calendar card. Its position follows
    /// the finger because the single calendar grid grows and shrinks during
    /// the drag; releasing it snaps cleanly to either a week or a month.
    private var expandCollapseHandle: some View {
        VStack(spacing: 6) {
            Capsule()
                .fill(AppColor.dotInactive)
                .frame(width: 36, height: 5)
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColor.textMuted)
                .rotationEffect(.degrees(180 * calendarExpansion))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
        .contentShape(Rectangle())
        .highPriorityGesture(
            // The handle moves as the grid changes height. Measuring this
            // pan in global coordinates keeps `translation` stable instead
            // of recalculating it against the moving handle itself.
            DragGesture(minimumDistance: 0, coordinateSpace: .global)
                .onChanged { value in
                    if dragStartExpansion == nil {
                        dragStartExpansion = calendarExpansion
                        isDraggingCalendar = true
                    }

                    let start = dragStartExpansion ?? calendarExpansion
                    var transaction = Transaction()
                    transaction.animation = nil
                    withTransaction(transaction) {
                        calendarExpansion = clamped(
                            start + value.translation.height / calendarExpansionTravel
                        )
                    }
                }
                .onEnded { value in
                    let start = dragStartExpansion ?? calendarExpansion
                    let projectedProgress = clamped(
                        start + value.predictedEndTranslation.height / calendarExpansionTravel
                    )
                    dragStartExpansion = nil
                    isDraggingCalendar = false

                    withAnimation(Self.expandAnimation) {
                        calendarExpansion = projectedProgress >= 0.5 ? 1 : 0
                    }
                }
        )
    }

    /// Paging gesture on `calendarGrid`: collapsed reads it as a
    /// horizontal swipe between weeks, expanded reads it as a vertical
    /// swipe between months -- matching how a week strip pages
    /// side-to-side and a month grid pages top-to-bottom elsewhere on
    /// iOS. `onChanged` just follows the finger (no animation, mirroring
    /// the handle-drag gesture above); `onEnded` uses the predicted end
    /// translation, so a quick flick pages even with little on-screen
    /// movement, then snaps back to 0 either way.
    private var calendarPagingGesture: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                isDraggingCalendar = true
                var transaction = Transaction()
                transaction.animation = nil
                withTransaction(transaction) {
                    if isMonthMode {
                        monthDragOffset = value.translation.height
                    } else {
                        weekDragOffset = value.translation.width
                    }
                }
            }
            .onEnded { value in
                isDraggingCalendar = false
                withAnimation(Self.expandAnimation) {
                    if isMonthMode {
                        if value.predictedEndTranslation.height < -Self.monthSwipeThreshold {
                            shiftSelectedDate(byMonths: 1)
                        } else if value.predictedEndTranslation.height > Self.monthSwipeThreshold {
                            shiftSelectedDate(byMonths: -1)
                        }
                        monthDragOffset = 0
                    } else {
                        if value.predictedEndTranslation.width < -Self.weekSwipeThreshold {
                            shiftSelectedDate(byDays: 7)
                        } else if value.predictedEndTranslation.width > Self.weekSwipeThreshold {
                            shiftSelectedDate(byDays: -7)
                        }
                        weekDragOffset = 0
                    }
                }
            }
    }

    // MARK: - Calendar card

    private var calendarCard: some View {
        Card(radius: Radius.cardLarge) {
            VStack(spacing: 14) {
                HStack {
                    Text(rangeTitle)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundColor(AppColor.ink)
                    Spacer()
                    if !isMonthMode {
                        weekNavButtons
                    }
                }

                weekdayHeader

                calendarGrid

                expandCollapseHandle
            }
        }
    }

    private var weekNavButtons: some View {
        HStack(spacing: 8) {
            navButton(systemName: "chevron.left") {
                shiftSelectedDate(byDays: -7)
            }
            navButton(systemName: "chevron.right") {
                shiftSelectedDate(byDays: 7)
            }
        }
    }

    private func navButton(systemName: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(AppColor.textSecondary)
                .frame(width: 28, height: 28)
                .background(AppColor.screenBackground)
                .clipShape(Circle())
        }
    }

    private var weekdayHeader: some View {
        HStack(spacing: 4) {
            ForEach(ScheduleMocks.weekdaySymbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(AppColor.textMuted)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    /// One grid serves both layouts. When collapsed, the clipping window
    /// shows only the selected week; as the window grows, the same grid
    /// slides into its month position and reveals the surrounding weeks.
    private var calendarGrid: some View {
        let weeks = monthGrid(containing: selectedDate)
        let selectedWeekIndex = weeks.firstIndex { week in
            week.contains { calendar.isDate($0, inSameDayAs: selectedDate) }
        } ?? 0
        let progress = calendarExpansion
        let collapsedOffset = -CGFloat(selectedWeekIndex) * calendarRowStride

        return VStack(spacing: Self.calendarRowSpacing) {
            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 4) {
                    ForEach(week, id: \.self) { date in
                        dayCell(
                            date,
                            dimmed: !calendar.isDate(date, equalTo: selectedDate, toGranularity: .month)
                        )
                    }
                }
                .frame(height: Self.calendarRowHeight)
            }
        }
        .offset(x: weekDragOffset, y: collapsedOffset * (1 - progress) + monthDragOffset)
        .frame(maxWidth: .infinity, alignment: .top)
        .frame(height: calendarVisibleHeight, alignment: .top)
        .clipped()
        .gesture(calendarPagingGesture)
    }

    private func dayCell(_ date: Date, dimmed: Bool = false) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDate(date, inSameDayAs: Date())
        let hasEntries = calendar.isDate(date, inSameDayAs: Date())

        return Button {
            selectedDate = date
        } label: {
            VStack(spacing: 4) {
                Text("\(calendar.component(.day, from: date))")
                    .font(.system(size: 13, weight: isToday ? .bold : .semibold))
                Circle()
                    .fill(isSelected ? .white : AppColor.brand)
                    .frame(width: 4, height: 4)
                    .opacity(hasEntries ? 1 : 0)
            }
            .foregroundColor(dayCellForeground(isSelected: isSelected, dimmed: dimmed))
            .frame(maxWidth: .infinity)
            .frame(height: Self.calendarRowHeight)
            .background(isSelected ? AppColor.brand : Color.clear)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func dayCellForeground(isSelected: Bool, dimmed: Bool) -> Color {
        if isSelected { return .white }
        if dimmed { return AppColor.textMuted.opacity(0.5) }
        return AppColor.ink
    }

    // MARK: - Selected day summary + entries

    private var selectedDaySummary: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Self.weekdayFormatter.string(from: selectedDate)), \(Self.dayMonthFormatter.string(from: selectedDate))")
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text(isSelectedToday ? Strings.Schedule.appointmentsCount(ScheduleMocks.todayEntries.filter { !$0.isBreak }.count) : Strings.Schedule.noAppointmentsTitle)
                .font(.system(size: 12.5))
                .foregroundColor(AppColor.textSecondary)
        }
    }

    private func entryRow(_ entry: ScheduleEntry) -> some View {
        Card(radius: Radius.cardSmall, padding: 11) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Text(entry.time)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(entry.isBreak ? AppColor.textSecondary : AppColor.brand)
                        .frame(width: 52, height: 52)
                        .background(entry.isBreak ? AppColor.screenBackground : AppColor.brandTint)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(entry.title)
                            .font(AppFont.rowTitle)
                            .foregroundColor(entry.isBreak ? AppColor.textSecondary : AppColor.ink)
                        if !entry.subtitle.isEmpty {
                            Text(entry.subtitle)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(AppColor.textSecondary)
                        }
                    }

                    Spacer()

                    if let price = entry.price {
                        Text(price)
                            .font(AppFont.rowTitle)
                            .foregroundColor(AppColor.ink)
                    }
                }

                if let additionalInfo = entry.additionalInfo {
                    AppointmentAdditionalInfoView(text: additionalInfo)
                }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Text(Strings.Schedule.noAppointmentsTitle)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
            Text(Strings.Schedule.noAppointmentsSubtitle)
                .font(.system(size: 12.5))
                .foregroundColor(AppColor.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .foregroundColor(AppColor.dashedBorder)
        )
    }

    private var actionRow: some View {
        HStack(spacing: 8) {
            PrimaryButton(title: Strings.Schedule.addAppointment, style: .brand) {
                appState.openNewAppointment()
            }
            SecondaryButton(title: Strings.Schedule.addBreak) {}
        }
    }

    // MARK: - Date math

    private var calendarRowStride: CGFloat {
        Self.calendarRowHeight + Self.calendarRowSpacing
    }

    private var calendarExpansionTravel: CGFloat {
        max(1, calendarFullHeight - Self.calendarRowHeight)
    }

    private var calendarFullHeight: CGFloat {
        let rowCount = monthGrid(containing: selectedDate).count
        return CGFloat(rowCount) * Self.calendarRowHeight
            + CGFloat(max(0, rowCount - 1)) * Self.calendarRowSpacing
    }

    private var calendarVisibleHeight: CGFloat {
        Self.calendarRowHeight + calendarExpansionTravel * calendarExpansion
    }

    private func clamped(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    private func startOfWeek(for date: Date) -> Date {
        let components = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        return calendar.date(from: components) ?? date
    }

    private func weekDates(containing date: Date) -> [Date] {
        let start = startOfWeek(for: date)
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private func monthGrid(containing date: Date) -> [[Date]] {
        let comps = calendar.dateComponents([.year, .month], from: date)
        guard let firstOfMonth = calendar.date(from: comps),
              let range = calendar.range(of: .day, in: .month, for: firstOfMonth) else { return [] }

        let firstWeekStart = startOfWeek(for: firstOfMonth)
        let lastOfMonth = calendar.date(byAdding: .day, value: range.count - 1, to: firstOfMonth) ?? firstOfMonth
        let lastWeekStart = startOfWeek(for: lastOfMonth)
        let weekCount = (calendar.dateComponents([.weekOfYear], from: firstWeekStart, to: lastWeekStart).weekOfYear ?? 0) + 1

        var weeks: [[Date]] = []
        var cursor = firstWeekStart
        for _ in 0..<weekCount {
            weeks.append((0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: cursor) })
            cursor = calendar.date(byAdding: .day, value: 7, to: cursor) ?? cursor
        }
        return weeks
    }

    private func shiftSelectedDate(byDays days: Int) {
        selectedDate = calendar.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
    }

    private func shiftSelectedDate(byMonths months: Int) {
        selectedDate = calendar.date(byAdding: .month, value: months, to: selectedDate) ?? selectedDate
    }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEEE"
        return formatter
    }()

    private static let dayMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let monthYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()

    private var rangeTitle: String {
        if isMonthMode {
            return Self.monthYearFormatter.string(from: selectedDate)
        }
        let dates = weekDates(containing: selectedDate)
        guard let first = dates.first, let last = dates.last else { return "" }
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            let dayOnly = DateFormatter()
            dayOnly.dateFormat = "d"
            return "\(Self.dayMonthFormatter.string(from: first)) – \(dayOnly.string(from: last))"
        }
        return "\(Self.dayMonthFormatter.string(from: first)) – \(Self.dayMonthFormatter.string(from: last))"
    }
}

#Preview {
    ScheduleView().environmentObject(AppState())
}
