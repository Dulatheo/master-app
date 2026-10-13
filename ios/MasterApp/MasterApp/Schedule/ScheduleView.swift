import SwiftUI

/// Offers only free, quarter-hour slots; saving never overlaps a visit.
struct ScheduleBreakSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let date: Date
    @State private var minutes = 30
    @State private var start: Date?
    @State private var saveFailed = false
    @State private var isSaving = false

    init(date: Date, initialStart: Date? = nil) {
        self.date = date
        _start = State(initialValue: initialStart)
    }

    private var starts: [Date] { appState.availableStarts(on: date, minutes: minutes) }
    private var selectedStart: Date? {
        if let start { return start }
        return starts.first
    }
    private var isTimeAvailable: Bool { selectedStart.map { starts.contains($0) } ?? false }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(BookingCalendar.display(date, date: .complete, time: .omitted))
                    Picker(Strings.Schedule.durationPickerLabel, selection: $minutes) {
                        ForEach([15, 30, 45, 60, 90, 120], id: \.self) { value in
                            Text(Strings.Common.minutesShort(value)).tag(value)
                        }
                    }
                    if starts.isEmpty {
                        Text(Strings.Schedule.noFreeTimeForBreak)
                            .foregroundColor(AppColor.textSecondary)
                    } else {
                        Picker(Strings.Schedule.startPickerLabel, selection: Binding(
                            get: { selectedStart }, set: { start = $0 }
                        )) {
                            if let selectedStart, !starts.contains(selectedStart) {
                                Text(BookingCalendar.time(selectedStart)).tag(Optional(selectedStart))
                            }
                            ForEach(starts, id: \.self) { value in
                                Text(BookingCalendar.time(value)).tag(Optional(value))
                            }
                        }
                    }
                    if let selectedStart, !isTimeAvailable {
                        Text("\(BookingCalendar.time(selectedStart)) · \(Strings.Schedule.timeUnavailableAlertTitle)")
                            .font(.caption).foregroundColor(.red)
                    }
                }
                .listRowBackground(AppColor.cardBackground)
            }
            .scrollContentBackground(.hidden)
            .background(AppColor.screenBackground)
            .foregroundColor(AppColor.ink)
            .navigationTitle(Strings.Schedule.addBreakTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Strings.Registration.cancel) { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: Strings.Schedule.addBreakTitle, style: isTimeAvailable ? .brand : .disabled) {
                    guard isTimeAvailable, let selectedStart else { return }
                    guard !isSaving else { return }
                    isSaving = true
                    Task {
                        if await appState.saveBreak(start: selectedStart, minutes: minutes) { dismiss() }
                        else { saveFailed = true }
                        isSaving = false
                    }
                }
                .padding(Spacing.lg)
                .background(.bar)
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .presentationDetents([.medium, .large])
        .disabled(isSaving)
        .interactiveDismissDisabled(isSaving)
        .alert(Strings.Schedule.timeUnavailableAlertTitle, isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? Strings.NewAppointment.timeUnavailableMessage) }
    }
}

/// Week/month calendar with mock appointments and visits created in this session.
struct ScheduleView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("schedule.displayMode") private var displayMode = "list"
    @State private var calendarExpansion: CGFloat = 0
    @State private var dragStartExpansion: CGFloat?
    @State private var isDraggingCalendar = false
    @State private var handleMovedBeyondTap = false
    @State private var calendarScrollAnchor = Date()
    @State private var visibleMonth = Date()
    @State private var weekDragOffset: CGFloat = 0
    @State private var weekPagerWidth: CGFloat = 1
    @State private var isSettlingWeekPage = false
    @State private var showBreakSheet = false
    @State private var confirmCloseDay = false
    @State private var saveFailed = false
    private var selectedDate: Date {
        get { appState.scheduleDate }
        nonmutating set { appState.scheduleDate = newValue }
    }

    private var entries: [ScheduleEntry] { appState.scheduleEntries(on: selectedDate) }

    private static let expandAnimation = Animation.spring(response: 0.35, dampingFraction: 0.85)
    private static let calendarRowHeight: CGFloat = 48
    private static let calendarRowSpacing: CGFloat = 6
    private static let calendarWeekScrollRange = -5_200...5_200
    private static let alternateMonthBackground = Color(hex: 0xF4F6F7)

    private var calendar: Calendar {
        var cal = BookingCalendar.calendar
        cal.firstWeekday = 2 // Monday
        return cal
    }

    private var isMonthMode: Bool {
        calendarExpansion >= 0.5
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker(Strings.Schedule.displayMode, selection: $displayMode) {
                    Text(Strings.Schedule.listMode).tag("list")
                    Text(Strings.Schedule.calendarMode).tag("calendar")
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.sm)

                if displayMode == "calendar" {
                    ScheduleCalendarView()
                } else {
                    scheduleContent
                }
            }
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(Strings.Schedule.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            if displayMode == "calendar" {
                                appState.openNewAppointment(date: selectedDate)
                            } else {
                                setMonthMode(!isMonthMode)
                            }
                        } label: {
                            Image(systemName: displayMode == "calendar" ? "plus" : (isMonthMode ? "rectangle.compress.vertical" : "calendar"))
                        }
                        .accessibilityLabel(displayMode == "calendar" ? Strings.Schedule.addAppointment : (isMonthMode ? Strings.Schedule.week : Strings.Schedule.month))
                        .disabled(displayMode == "calendar" && appState.isDayClosed(selectedDate))
                    }
                }
                .sheet(isPresented: $showBreakSheet) {
                    ScheduleBreakSheet(date: selectedDate)
                }
                .alert(Strings.Schedule.closeDayConfirmTitle, isPresented: $confirmCloseDay) {
                    Button(Strings.Schedule.closeDayButton, role: .destructive) {
                        Task { saveFailed = !(await appState.saveDayClosed(selectedDate, closed: true)) }
                    }
                    Button(Strings.Registration.cancel, role: .cancel) {}
                } message: {
                    Text(Strings.Schedule.closeDayMessage(date: BookingCalendar.display(selectedDate, date: .abbreviated, time: .omitted)))
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
        .onAppear {
            if displayMode != "list" && displayMode != "calendar" { displayMode = "list" }
        }
    }

    private var scheduleContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                calendarCard
                    .padding(.top, 14)

                selectedDaySummary
                    .padding(.top, 18)
                    .padding(.bottom, 10)

                if appState.isDayClosed(selectedDate) {
                    Text(Strings.Schedule.dayClosedNotice)
                        .font(AppFont.body)
                        .foregroundColor(AppColor.textSecondary)
                        .padding(.vertical, Spacing.base)
                }
                if !entries.isEmpty {
                    VStack(spacing: 8) {
                        ForEach(entries) { entry in
                            entryRow(entry)
                        }
                    }
                } else {
                    emptyState
                }

                actionRow
                    .padding(.top, 14)

                Button(appState.isDayClosed(selectedDate) ? Strings.Schedule.reopenDayButton : Strings.Schedule.closeDayButton) {
                    if appState.isDayClosed(selectedDate) {
                        Task { saveFailed = !(await appState.saveDayClosed(selectedDate, closed: false)) }
                    } else {
                        confirmCloseDay = true
                    }
                }
                    .buttonStyle(AppButtonStyle(variant: .destructive))
                    .padding(.top, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDisabled(isDraggingCalendar)
        .onChange(of: appState.scheduleDate) { date in
            // Native tabs retain this view while another tab or the booking
            // sheet selects a date. Recenter only for those external changes;
            // tapping a day in the month grid must not interrupt scrolling.
            if isMonthMode && (appState.screen != .schedule || appState.isNewAppointmentPresented) {
                resetMonthScroll(to: date)
            }
        }
    }

    private func setMonthMode(_ value: Bool) {
        if value {
            resetMonthScroll(to: selectedDate)
        }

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
                        handleMovedBeyondTap = false
                        isDraggingCalendar = true
                        if calendarExpansion < 0.5 {
                            resetMonthScroll(to: selectedDate)
                        }
                    }

                    // Remember movement throughout the touch, so a drag
                    // returning to its starting point is not treated as a tap.
                    if hypot(value.translation.width, value.translation.height) >= 8 {
                        handleMovedBeyondTap = true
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
                    let wasTap = !handleMovedBeyondTap
                        && hypot(value.translation.width, value.translation.height) < 8
                    dragStartExpansion = nil
                    isDraggingCalendar = false
                    handleMovedBeyondTap = false

                    if wasTap {
                        setMonthMode(start < 0.5)
                        return
                    }

                    let projectedProgress = clamped(
                        start + value.predictedEndTranslation.height / calendarExpansionTravel
                    )

                    if projectedProgress >= 0.5 {
                        resetMonthScroll(to: selectedDate)
                    }

                    withAnimation(Self.expandAnimation) {
                        calendarExpansion = projectedProgress >= 0.5 ? 1 : 0
                    }
                }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isMonthMode ? Strings.Schedule.week : Strings.Schedule.month)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { setMonthMode(!isMonthMode) }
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
                }

                weekdayHeader

                calendarGrid

                expandCollapseHandle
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

    /// The week pager and vertical calendar share the same selected-week
    /// anchor. During expansion the visible window simply grows around that
    /// week; when it reaches month mode, the same calendar keeps scrolling.
    private var calendarGrid: some View {
        ZStack(alignment: .top) {
            weekPager
                .opacity(1 - calendarExpansion)

            infiniteMonthScroller
                .opacity(calendarExpansion)
                .allowsHitTesting(isMonthMode)
        }
        .frame(height: calendarVisibleHeight, alignment: .top)
        .clipped()
    }

    /// The compact calendar keeps the previous, current, and next weeks in
    /// one horizontal strip. Its offset is updated during the drag itself,
    /// so the dates move with the user's finger before it is released.
    private var weekPager: some View {
        GeometryReader { proxy in
            let pageWidth = proxy.size.width

            HStack(spacing: 0) {
                weekRow(for: -7)
                    .frame(width: pageWidth)
                weekRow(for: 0)
                    .frame(width: pageWidth)
                weekRow(for: 7)
                    .frame(width: pageWidth)
            }
            .offset(x: -pageWidth + weekDragOffset)
            .onAppear { weekPagerWidth = pageWidth }
            .onChange(of: proxy.size.width) { weekPagerWidth = $0 }
        }
        .frame(height: Self.calendarRowHeight)
        .clipped()
        .highPriorityGesture(
            DragGesture(minimumDistance: 8, coordinateSpace: .global)
                .onChanged { value in
                    guard !isSettlingWeekPage else { return }
                    weekDragOffset = min(
                        max(value.translation.width, -calendarPagerWidthLimit),
                        calendarPagerWidthLimit
                    )
                }
                .onEnded { value in
                    guard !isSettlingWeekPage else { return }
                    finishWeekDrag(translation: value.translation.width)
                }
        )
    }

    private func weekRow(for dayOffset: Int) -> some View {
        let date = calendar.date(byAdding: .day, value: dayOffset, to: selectedDate) ?? selectedDate

        return HStack(spacing: 4) {
            ForEach(weekDates(containing: date), id: \.self) { date in
                dayCell(date)
            }
        }
    }

    /// A lazy, vertically scrollable sequence of weeks. This keeps the
    /// expanded state as one continuous calendar rather than stitching
    /// together individual, overlapping month grids.
    private var infiniteMonthScroller: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: Self.calendarRowSpacing) {
                    ForEach(Self.calendarWeekScrollRange, id: \.self) { offset in
                        calendarWeekRow(for: offset)
                            .background(
                                GeometryReader { geometry in
                                    Color.clear.preference(
                                        key: MonthScrollPositionKey.self,
                                        value: [offset: geometry.frame(in: .named("monthScroller")).minY]
                                    )
                                }
                            )
                    }
                }
            }
            .coordinateSpace(name: "monthScroller")
            .onAppear {
                proxy.scrollTo(0, anchor: .top)
            }
            .onChange(of: calendarScrollAnchor) { _ in
                proxy.scrollTo(0, anchor: .top)
            }
            .onPreferenceChange(MonthScrollPositionKey.self) { positions in
                guard let closestMonthOffset = positions.min(by: {
                    abs($0.value) < abs($1.value)
                })?.key else {
                    return
                }

                let month = calendar.date(
                    byAdding: .weekOfYear,
                    value: closestMonthOffset,
                    to: calendarScrollAnchor
                ) ?? calendarScrollAnchor
                visibleMonth = startOfMonth(for: month)
            }
        }
        .frame(height: calendarVisibleHeight, alignment: .top)
    }

    private func calendarWeekRow(for weekOffset: Int) -> some View {
        let week = calendar.date(
            byAdding: .weekOfYear,
            value: weekOffset,
            to: calendarScrollAnchor
        ) ?? calendarScrollAnchor

        return HStack(spacing: 4) {
            ForEach(weekDates(containing: week), id: \.self) { date in
                dayCell(date, showsMonthContext: true)
            }
        }
        .frame(height: Self.calendarRowHeight)
        .id(weekOffset)
    }

    private func dayCell(
        _ date: Date,
        dimmed: Bool = false,
        showsMonthContext: Bool = false
    ) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: selectedDate)
        let isToday = calendar.isDate(date, inSameDayAs: Date())
        let hasEntries = !appState.scheduleEntries(on: date).filter { !$0.isBreak }.isEmpty
        let isFirstDayOfMonth = calendar.component(.day, from: date) == 1

        return Button {
            selectedDate = date
        } label: {
            ZStack {
                if showsMonthContext && isFirstDayOfMonth {
                    Text(monthAbbreviation(for: date))
                        .font(.system(size: 8, weight: .bold))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 3)
                }

                VStack(spacing: 4) {
                    Text("\(calendar.component(.day, from: date))")
                        .font(.system(size: 13, weight: isToday ? .bold : .semibold))
                    Circle()
                        .fill(isSelected ? .white : AppColor.brand)
                        .frame(width: 4, height: 4)
                        .opacity(hasEntries ? 1 : 0)
                }
                .offset(y: showsMonthContext && isFirstDayOfMonth ? 6 : 0)
            }
            .foregroundColor(dayCellForeground(isSelected: isSelected, dimmed: dimmed))
            .frame(maxWidth: .infinity)
            .frame(height: Self.calendarRowHeight)
            .background(
                isSelected
                    ? AppColor.brand
                    : (showsMonthContext ? monthBackground(for: date) : Color.clear)
            )
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private func monthBackground(for date: Date) -> Color {
        calendar.component(.month, from: date).isMultiple(of: 2)
            ? Self.alternateMonthBackground
            : AppColor.cardBackground
    }

    private func monthAbbreviation(for date: Date) -> String {
        String(Self.shortMonthFormatter.string(from: date).prefix(3))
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
            Text(entries.isEmpty ? Strings.Schedule.noAppointmentsTitle : Strings.Schedule.appointmentsCount(entries.filter { !$0.isBreak }.count))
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

                if let place = entry.workplace { Text(place).font(AppFont.body).foregroundColor(AppColor.textSecondary) }
                if let additionalInfo = entry.additionalInfo {
                    AppointmentAdditionalInfoView(text: additionalInfo)
                }
            }
        }
        .overlay(alignment: .leading) {
            if !entry.isBreak {
                Rectangle()
                    .fill(ServicePalette.display(entry.serviceColor))
                    .frame(width: 3)
                    .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous))
        .modifier(AppointmentRowMenu(appointmentID: entry.id, clientName: entry.title, isEnabled: !entry.isBreak))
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
                appState.openNewAppointment(date: selectedDate)
            }
            SecondaryButton(title: Strings.Schedule.addBreak) { showBreakSheet = true }
        }
        .disabled(appState.isDayClosed(selectedDate))
    }

    // MARK: - Date math

    private var calendarRowStride: CGFloat {
        Self.calendarRowHeight + Self.calendarRowSpacing
    }

    private var calendarPagerWidthLimit: CGFloat {
        max(1, weekPagerWidth)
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

    private func startOfMonth(for date: Date) -> Date {
        let components = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: components) ?? date
    }

    private func resetMonthScroll(to date: Date) {
        let month = startOfMonth(for: date)
        calendarScrollAnchor = startOfWeek(for: date)
        visibleMonth = month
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

    private func selectWeek(by days: Int) {
        withAnimation(.easeInOut(duration: 0.25)) {
            selectedDate = calendar.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
        }
    }

    private func finishWeekDrag(translation: CGFloat) {
        let threshold = calendarPagerWidthLimit * 0.25
        let days: Int?

        if translation <= -threshold {
            days = 7
        } else if translation >= threshold {
            days = -7
        } else {
            days = nil
        }

        guard let days else {
            withAnimation(.easeOut(duration: 0.2)) {
                weekDragOffset = 0
            }
            return
        }

        isSettlingWeekPage = true
        withAnimation(.easeOut(duration: 0.2)) {
            weekDragOffset = days > 0 ? -calendarPagerWidthLimit : calendarPagerWidthLimit
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            var transaction = Transaction()
            transaction.animation = nil
            withTransaction(transaction) {
                selectedDate = calendar.date(byAdding: .day, value: days, to: selectedDate) ?? selectedDate
                weekDragOffset = 0
                isSettlingWeekPage = false
            }
        }
    }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EEEE"
        return formatter
    }()

    private static let dayMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "MMM d"
        return formatter
    }()

    private static let monthYearFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "MMMM yyyy"
        return formatter
    }()

    private static let shortMonthFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "MMM"
        return formatter
    }()

    private var rangeTitle: String {
        if isMonthMode {
            return Self.monthYearFormatter.string(from: visibleMonth)
        }
        let dates = weekDates(containing: selectedDate)
        guard let first = dates.first, let last = dates.last else { return "" }
        if calendar.isDate(first, equalTo: last, toGranularity: .month) {
            let dayOnly = DateFormatter()
            dayOnly.timeZone = BookingCalendar.calendar.timeZone
            dayOnly.dateFormat = "d"
            return "\(Self.dayMonthFormatter.string(from: first)) – \(dayOnly.string(from: last))"
        }
        return "\(Self.dayMonthFormatter.string(from: first)) – \(Self.dayMonthFormatter.string(from: last))"
    }
}

private struct MonthScrollPositionKey: PreferenceKey {
    static var defaultValue: [Int: CGFloat] = [:]

    static func reduce(value: inout [Int: CGFloat], nextValue: () -> [Int: CGFloat]) {
        value.merge(nextValue(), uniquingKeysWith: { _, newest in newest })
    }
}

#Preview {
    ScheduleView().environmentObject(AppState())
}
