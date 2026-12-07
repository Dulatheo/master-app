import SwiftUI
import UIKit

private enum ScheduleCalendarFormatting {
    static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }
    static var style: Date.FormatStyle { BookingCalendar.formatStyle.locale(locale) }
    static func fullDate(_ date: Date) -> String {
        date.formatted(style.weekday(.wide).day().month(.wide).year())
    }
}

private struct MonthDateFrames: PreferenceKey {
    static var defaultValue: [Date: CGRect] = [:]
    static func reduce(value: inout [Date: CGRect], nextValue: () -> [Date: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct WeekDateFrames: PreferenceKey {
    static var defaultValue: [Date: CGRect] = [:]
    static func reduce(value: inout [Date: CGRect], nextValue: () -> [Date: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

private struct MonthRowFrames: PreferenceKey {
    static var defaultValue: [Date: CGRect] = [:]
    static func reduce(value: inout [Date: CGRect], nextValue: () -> [Date: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

/// Geometry preferences can change several times during a lazy layout pass.
/// Collect the latest measurements without invalidating the view, then publish
/// them together on the next main-queue turn, outside that layout pass.
private final class CalendarFrameBuffer {
    var month: [Date: CGRect] = [:]
    var rows: [Date: CGRect] = [:]
    var week: [Date: CGRect] = [:]
    var updateScheduled = false
}

/// One calendar surface: the selected month row folds into the week selector.
/// Both modes read the same session data as the original appointment list.
struct ScheduleCalendarView: View {
    @EnvironmentObject private var model: ScheduleViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var referenceMonth = ScheduleCalendarLayout.calendar.dateInterval(of: .month, for: Date())!.start
    @State private var lowerMonth = -120
    @State private var upperMonth = 120
    @State private var showTimeline = true
    @State private var progress: CGFloat = 1
    @State private var isTransitioning = false
    @State private var animationRunning = false
    @State private var pendingCollapse = false
    @State private var frameBuffer = CalendarFrameBuffer()
    @State private var monthFrames: [Date: CGRect] = [:]
    @State private var monthRowFrames: [Date: CGRect] = [:]
    @State private var sourceRowBottom: CGFloat = ScheduleCalendarLayout.weekHeaderHeight
    @State private var weekFrames: [Date: CGRect] = [:]
    @State private var departureFrames: [Date: CGRect] = [:]
    @State private var movingWeek: [Date] = []
    private var calendar: Calendar {
        var value = ScheduleCalendarLayout.calendar
        value.locale = ScheduleCalendarFormatting.locale
        return value
    }

    private func month(_ offset: Int) -> Date {
        calendar.date(byAdding: .month, value: offset, to: referenceMonth) ?? referenceMonth
    }

    var body: some View {
        ScrollViewReader { proxy in
            GeometryReader { geometry in
                let transition = ScheduleCalendarLayout.Transition(
                    sourceRowBottom: sourceRowBottom, viewportHeight: geometry.size.height, progress: progress)
                ZStack(alignment: .top) {
                    // The month list is a long lazy stack that scrolls to the selected month
                    // on appear; building it behind the timeline made opening the tab hang.
                    // It exists only while visible or while folding to/from the week.
                    if !showTimeline || isTransitioning || pendingCollapse {
                        monthOverview(proxy: proxy)
                            // Measure before applying the visual offset: reverse transitions
                            // must use the original scroll position, not translated coordinates.
                            .coordinateSpace(name: "scheduleMonthSurface")
                            .offset(y: reduceMotion ? 0 : transition.monthOffset)
                            .opacity(reduceMotion ? 1 - progress : 1 - max(0, (progress - 0.75) / 0.25))
                            .allowsHitTesting(!showTimeline && !isTransitioning)
                            .accessibilityHidden(showTimeline)
                    }

                    if showTimeline {
                        ScheduleDayTimelineView(
                            revealProgress: progress,
                            hidesWeekDates: isTransitioning && !reduceMotion,
                            sourceRowBottom: sourceRowBottom
                        )
                        .allowsHitTesting(!isTransitioning && !pendingCollapse)
                    }

                    if isTransitioning && !reduceMotion {
                        movingDates
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .coordinateSpace(name: "scheduleCalendarTransition")
                // "+" from the month overview first opens the selected day.
                .onChange(of: model.timelineQuickCreate) { requested in
                    if requested && !showTimeline { openTimeline(on: model.scheduleDate) }
                }
                .clipped()
                .onPreferenceChange(MonthDateFrames.self) { frames in
                    frameBuffer.month = frames
                    scheduleFrameUpdate(in: geometry.size)
                }
                .onPreferenceChange(MonthRowFrames.self) { frames in
                    frameBuffer.rows = frames
                    scheduleFrameUpdate(in: geometry.size)
                }
                .onPreferenceChange(WeekDateFrames.self) { frames in
                    frameBuffer.week = frames
                    scheduleFrameUpdate(in: geometry.size)
                }
                .toolbar {
                    // Timeline shown: open the months. Months shown: fold back to the selected day's week.
                    ToolbarItem(placement: .navigationBarLeading) {
                        if showTimeline {
                            Button {
                                pendingCollapse = true
                                if !beginCollapseIfVisible(in: geometry.size) {
                                    scroll(to: model.scheduleDate, proxy: proxy)
                                }
                            } label: {
                                Image(systemName: "calendar")
                            }
                            .accessibilityLabel(Strings.Schedule.month)
                            .disabled(isTransitioning || pendingCollapse)
                        } else {
                            Button {
                                openTimeline(on: model.scheduleDate)
                            } label: {
                                Image(systemName: "rectangle.compress.vertical")
                            }
                            .accessibilityLabel(Strings.Schedule.week)
                            .disabled(isTransitioning)
                        }
                    }
                }
            }
        }
        .onChange(of: model.timelineHighlight) { id in
            if id != nil && !showTimeline {
                showTimeline = true
                progress = 1
                pendingCollapse = false
            }
        }
    }

    private func scheduleFrameUpdate(in size: CGSize) {
        guard !frameBuffer.updateScheduled else { return }
        frameBuffer.updateScheduled = true
        DispatchQueue.main.async {
            frameBuffer.updateScheduled = false
            if monthFrames != frameBuffer.month { monthFrames = frameBuffer.month }
            if monthRowFrames != frameBuffer.rows { monthRowFrames = frameBuffer.rows }
            if weekFrames != frameBuffer.week { weekFrames = frameBuffer.week }
            if pendingCollapse {
                beginCollapseIfVisible(in: size)
            } else if isTransitioning && !animationRunning && progress == 0,
                weekFrames[calendar.startOfDay(for: model.scheduleDate)] != nil
            {
                animate(to: 1)
            }
        }
    }

    private func monthOverview(proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 0) {
            weekdayLabels
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, 10)
            ScrollView {
                LazyVStack(spacing: 20) {
                    Button(Strings.Schedule.previousMonths) {
                        let anchor = lowerMonth
                        lowerMonth -= 120
                        DispatchQueue.main.async { proxy.scrollTo(anchor, anchor: .top) }
                    }
                    ForEach(lowerMonth...upperMonth, id: \.self) { offset in
                        monthSection(month(offset)).id(offset)
                    }
                    Button(Strings.Schedule.nextMonths) { upperMonth += 120 }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.bottom, Spacing.lg)
            }
        }
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button(Strings.CalendarPicker.today) {
                    model.scheduleDate = Date()
                    scroll(to: Date(), proxy: proxy)
                }
                .buttonStyle(AppButtonStyle(variant: .secondary))
                Spacer(minLength: 180)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
        }
        .onAppear { scroll(to: model.scheduleDate, proxy: proxy) }
    }

    private func openTimeline(on date: Date) {
        guard !isTransitioning else { return }
        model.scheduleDate = date
        movingWeek = ScheduleCalendarLayout.week(containing: date)
        departureFrames = monthFrames
        sourceRowBottom =
            monthRowFrames[calendar.startOfDay(for: date)]?.maxY
            ?? (monthFrames[calendar.startOfDay(for: date)]?.maxY ?? 50) + 26
        isTransitioning = true
        showTimeline = true
    }

    @discardableResult
    private func beginCollapseIfVisible(in size: CGSize) -> Bool {
        let selected = calendar.startOfDay(for: model.scheduleDate)
        guard let frame = monthFrames[selected], frame.midY > 0, frame.midY < size.height,
            let row = monthRowFrames[selected], row.minY <= frame.minY, row.maxY >= frame.maxY
        else { return false }
        movingWeek = ScheduleCalendarLayout.week(containing: selected)
        departureFrames = monthFrames
        sourceRowBottom = row.maxY
        pendingCollapse = false
        isTransitioning = true
        animate(to: 0)
        return true
    }

    private func animate(to target: CGFloat) {
        guard !animationRunning else { return }
        animationRunning = true
        let duration = reduceMotion ? 0.15 : 0.42
        withAnimation(.easeInOut(duration: duration)) { progress = target }
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
            if target == 0 { showTimeline = false }
            // The month list is removed once the timeline is shown; its frames go stale.
            if target == 1 { monthFrames = [:]; monthRowFrames = [:] }
            isTransitioning = false
            animationRunning = false
        }
    }

    private var movingDates: some View {
        GeometryReader { geometry in
            let selected = calendar.startOfDay(for: model.scheduleDate)
            let selectedColumn = movingWeek.firstIndex(of: selected) ?? 0
            // A week can span two month sections. Keep its dates on the tapped row,
            // including the neighbouring month's dates that were blank in that row.
            let cellWidth = (geometry.size.width - Spacing.lg * 2) / 7
            ForEach(Array(movingWeek.enumerated()), id: \.element) { column, day in
                if let origin = departureFrames[selected] {
                    let from = CGPoint(x: origin.midX + CGFloat(column - selectedColumn) * cellWidth, y: origin.midY)
                    let to = weekFrames[day].map { CGPoint(x: $0.midX, y: $0.midY) } ?? from
                    Text(day.formatted(ScheduleCalendarFormatting.style.day()))
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundColor(day == selected ? .white : AppColor.ink)
                        .frame(width: 38, height: 38)
                        .background(day == selected ? AppColor.brand : .clear)
                        .clipShape(Circle())
                        .position(
                            x: from.x + (to.x - from.x) * progress,
                            y: from.y + (to.y - from.y) * progress)
                }
            }
        }
    }

    private func scroll(to date: Date, proxy: ScrollViewProxy) {
        let target = calendar.dateInterval(of: .month, for: date)!.start
        let offset = calendar.dateComponents([.month], from: referenceMonth, to: target).month ?? 0
        lowerMonth = min(lowerMonth, offset)
        upperMonth = max(upperMonth, offset)
        // Wait for a newly extended lazy range to participate in layout.
        DispatchQueue.main.async { proxy.scrollTo(offset, anchor: .top) }
    }

    private var weekdayLabels: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Text(calendar.shortStandaloneWeekdaySymbols[(index + 1) % 7])
                    .font(.caption.weight(.medium))
                    .foregroundColor(AppColor.textSecondary)
                    .frame(maxWidth: .infinity)
            }
        }
    }

    private func monthSection(_ month: Date) -> some View {
        let cells = ScheduleCalendarLayout.monthCells(month)
        return VStack(alignment: .leading, spacing: 12) {
            Text(month.formatted(ScheduleCalendarFormatting.style.month(.wide).year()))
                .font(AppFont.screenTitle)
                .foregroundColor(AppColor.ink)
                .accessibilityAddTraits(.isHeader)
            VStack(spacing: 0) {
                ForEach(0..<(cells.count / 7), id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { column in
                            if let date = cells[row * 7 + column] {
                                monthDay(date)
                            } else {
                                Color.clear.frame(maxWidth: .infinity).frame(height: 76)
                            }
                        }
                    }
                    .background(
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: MonthRowFrames.self,
                                value: Dictionary(
                                    uniqueKeysWithValues: cells[(row * 7)..<(row * 7 + 7)].compactMap { $0 }.map {
                                        (
                                            calendar.startOfDay(for: $0),
                                            geometry.frame(in: .named("scheduleMonthSurface"))
                                        )
                                    }))
                        })
                    Rectangle().fill(AppColor.divider).frame(height: 1)
                }
            }
            .background(AppColor.cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: Radius.cardSmall))
        }
    }

    private func monthDay(_ date: Date) -> some View {
        let entries = model.scheduleEntries(on: date)
        let today = calendar.isDateInToday(date)
        let selected = calendar.isDate(date, inSameDayAs: model.scheduleDate)
        return Button {
            openTimeline(on: date)
        } label: {
            VStack(spacing: 6) {
                Text(date.formatted(ScheduleCalendarFormatting.style.day()))
                    .font(.system(size: 17, weight: today || selected ? .bold : .medium))
                    .foregroundColor(
                        today ? .white : (calendar.isDateInWeekend(date) ? AppColor.textSecondary : AppColor.ink)
                    )
                    .frame(width: 38, height: 38)
                    .background(today ? AppColor.brand : (selected ? AppColor.brandTint : .clear))
                    .clipShape(Circle())
                    .background(
                        GeometryReader { geometry in
                            Color.clear.preference(
                                key: MonthDateFrames.self,
                                value: [
                                    calendar.startOfDay(for: date): geometry.frame(
                                        in: .named("scheduleMonthSurface"))
                                ])
                        }
                    )
                    .opacity(
                        isTransitioning && !reduceMotion && movingWeek.contains(calendar.startOfDay(for: date)) ? 0 : 1)
                HStack(spacing: 3) {
                    ForEach(Array(entries.prefix(3))) { entry in
                        Circle().fill(entry.isBreak ? AppColor.textMuted : ServicePalette.display(entry.serviceColor))
                            .frame(width: 5, height: 5)
                    }
                    if model.isDayClosed(date) {
                        Image(systemName: "lock.fill").font(.system(size: 8)).foregroundColor(AppColor.textMuted)
                    }
                }.frame(height: 8)
            }
            .frame(maxWidth: .infinity).frame(height: 76)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(ScheduleCalendarFormatting.fullDate(date))
        .accessibilityValue(
            model.isDayClosed(date)
                ? Strings.Schedule.dayClosedNotice
                : Strings.Schedule.appointmentsCount(entries.filter { !$0.isBreak }.count))
    }
}

private struct ScheduleDayTimelineView: View {
    let revealProgress: CGFloat
    let hidesWeekDates: Bool
    let sourceRowBottom: CGFloat
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var bookings: BookingsStore
    @EnvironmentObject private var model: ScheduleViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragOffset: CGFloat = 0
    @State private var settling = false
    @State private var selectedEntry: ScheduleEntry?
    @State private var dayDrag: CGFloat = 0
    @State private var daySettling = false
    @State private var todayTick = 0
    private var calendar: Calendar { ScheduleCalendarLayout.calendar }
    private var date: Date { model.scheduleDate }
    /// Previous, selected and next day. Identity is the start of each day so a
    /// page keeps its scroll position while the window slides by one day.
    private var dayPages: [Date] {
        let selected = calendar.startOfDay(for: date)
        return [-1, 0, 1].compactMap { calendar.date(byAdding: .day, value: $0, to: selected) }
    }
    var body: some View {
        GeometryReader { geometry in
            let transition = ScheduleCalendarLayout.Transition(
                sourceRowBottom: sourceRowBottom, viewportHeight: geometry.size.height, progress: revealProgress)
            VStack(spacing: 0) {
                weekSelector
                    .zIndex(1)
                dayPager
                .background(AppColor.screenBackground)
                // Reveal from the lower edge of the moving week, never from the
                // screen bottom. The opaque surface replaces the following weeks.
                .mask(alignment: .top) {
                    Rectangle().frame(height: reduceMotion ? geometry.size.height : transition.revealedHeight)
                }
                .offset(y: reduceMotion ? 0 : transition.timelineOffset)
                .opacity(reduceMotion ? revealProgress : 1)
            }
        }
        .sheet(item: $selectedEntry) { entry in
            if !entry.isBreak, bookings.booking(id: entry.id) != nil {
                // Same details sheet as the Schedule list and Home.
                AppointmentDetailSheet(bookingID: entry.id).appEnvironment(dependencies)
            } else {
                entryDetails(entry)
            }
        }
    }

    private func entryDetails(_ entry: ScheduleEntry) -> some View {
            NavigationStack {
                ScrollView {
                    Card {
                        VStack(alignment: .leading, spacing: 14) {
                            Text(entry.title).font(AppFont.screenTitle)
                            Text("\(entry.time) · \(Strings.Common.minutesShort(entry.durationMinutes))")
                                .foregroundColor(AppColor.brand)
                            Text(entry.subtitle)
                            if let price = entry.price { Text(price).font(AppFont.cardTitle) }
                            if let place = entry.workplace { Text(place).font(AppFont.body) }
                            if let note = entry.additionalInfo { Text(note).font(AppFont.body) }
                            if !entry.isBreak {
                                Divider()
                                CancelAppointmentButton(appointmentID: entry.id, clientName: entry.title) {
                                    selectedEntry = nil
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }.padding(Spacing.lg)
                }
                .foregroundColor(AppColor.ink)
                .background(AppColor.screenBackground)
                .navigationTitle(Strings.Schedule.appointmentDetails)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button(Strings.Registration.done) { selectedEntry = nil }
                    }
                }
            }
            .preferredColorScheme(.light)
            .presentationDetents([.medium, .large])
    }

    private var weekSelector: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            HStack(spacing: 0) {
                ForEach([-7, 0, 7], id: \.self) { offset in
                    weekRow(
                        containing: calendar.date(byAdding: .day, value: offset, to: date) ?? date,
                        reportsFrames: offset == 0
                    )
                    .frame(width: width)
                }
            }
            .offset(x: -width + dragOffset)
            .gesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged { value in
                        guard !settling else { return }
                        dragOffset = max(-width, min(width, value.translation.width))
                    }
                    .onEnded { value in
                        guard !settling else { return }
                        let travel = value.predictedEndTranslation.width
                        let direction = abs(travel) > width * 0.25 ? (travel < 0 ? 1 : -1) : 0
                        settling = true
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                            dragOffset = CGFloat(-direction) * width
                        }
                        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.2)) {
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                model.scheduleDate =
                                    calendar.date(byAdding: .day, value: direction * 7, to: date) ?? date
                                dragOffset = 0
                                settling = false
                            }
                        }
                    })
        }
        .frame(height: ScheduleCalendarLayout.weekHeaderHeight).clipped()
        .background(AppColor.cardBackground.opacity(revealProgress))
        .accessibilityAction(named: Text(Strings.Schedule.previousWeek)) { moveWeek(-1) }
        .accessibilityAction(named: Text(Strings.Schedule.nextWeek)) { moveWeek(1) }
    }

    private func moveWeek(_ offset: Int) {
        model.scheduleDate = calendar.date(byAdding: .day, value: offset * 7, to: date) ?? date
    }

    private func weekRow(containing day: Date, reportsFrames: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(ScheduleCalendarLayout.week(containing: day), id: \.self) { day in
                let selected = calendar.isDate(day, inSameDayAs: date)
                Button {
                    model.scheduleDate = day
                } label: {
                    VStack(spacing: 5) {
                        Text(day.formatted(ScheduleCalendarFormatting.style.weekday(.abbreviated))).font(.caption2)
                            .opacity(revealProgress)
                        Text(day.formatted(ScheduleCalendarFormatting.style.day())).font(
                            .system(size: 17, weight: .semibold)
                        )
                        .foregroundColor(selected ? .white : AppColor.ink)
                        .frame(width: 38, height: 38)
                        .background(selected ? AppColor.brand : .clear).clipShape(Circle())
                        .background(
                            GeometryReader { geometry in
                                Color.clear.preference(
                                    key: WeekDateFrames.self,
                                    value: reportsFrames
                                        ? [
                                            calendar.startOfDay(for: day): geometry.frame(
                                                in: .named("scheduleCalendarTransition"))
                                        ] : [:])
                            }
                        )
                        .opacity(hidesWeekDates ? 0 : revealProgress)
                    }
                    .foregroundColor(selected ? AppColor.brand : AppColor.textSecondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(settling)
                .accessibilityLabel(ScheduleCalendarFormatting.fullDate(day))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }

    /// Previous, shown and next day. A horizontal drag changes the day;
    /// a vertical drag still scrolls through the hours.
    private var dayPager: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            HStack(spacing: 0) {
                ForEach(dayPages, id: \.self) { page in
                    ScheduleTimelineDayPage(
                        date: page,
                        isActive: calendar.isDate(page, inSameDayAs: date),
                        daySettling: daySettling,
                        todayTick: todayTick,
                        selectedEntry: $selectedEntry,
                        onDrag: { translation in
                            guard !daySettling else { return }
                            dayDrag = min(max(translation, -width), width)
                        },
                        onDragEnd: { translation, velocity in
                            finishDayDrag(translation: translation, velocity: velocity, width: width)
                        }
                    )
                    .frame(width: width, height: geometry.size.height)
                }
            }
            .offset(x: -width + dayDrag)
        }
        .clipped()
        .safeAreaInset(edge: .bottom) {
            HStack {
                Button(Strings.CalendarPicker.today) {
                    guard !daySettling else { return }
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { dayDrag = 0 }
                    model.scheduleDate = Date()
                    todayTick += 1
                }
                .buttonStyle(AppButtonStyle(variant: .secondary))
                Spacer(minLength: 180)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
        }
        .accessibilityAction(named: Text(Strings.Schedule.previousDay)) { shiftDay(by: -1) }
        .accessibilityAction(named: Text(Strings.Schedule.nextDay)) { shiftDay(by: 1) }
    }

    private func shiftDay(by days: Int) {
        guard !daySettling else { return }
        model.scheduleDate = calendar.date(byAdding: .day, value: days, to: date) ?? date
    }

    private func finishDayDrag(translation: CGFloat, velocity: CGFloat, width: CGFloat) {
        guard !daySettling else { return }
        let direction = ScheduleCalendarLayout.dayPageDirection(translation: translation, velocity: velocity, width: width)
        daySettling = true
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
            dayDrag = CGFloat(-direction) * max(width, 1)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0 : 0.2)) {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                if direction != 0 {
                    model.scheduleDate = calendar.date(byAdding: .day, value: direction, to: date) ?? date
                }
                dayDrag = 0
                daySettling = false
            }
        }
    }
}

/// One day's hours. Three of these sit side by side so a horizontal swipe can reveal the next or previous day.
private struct ScheduleTimelineDayPage: View {
    let date: Date
    let isActive: Bool
    let daySettling: Bool
    let todayTick: Int
    @Binding var selectedEntry: ScheduleEntry?
    var onDrag: (CGFloat) -> Void
    var onDragEnd: (CGFloat, CGFloat) -> Void

    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var model: ScheduleViewModel
    @State private var confirmCloseDay = false
    @State private var closeDayFailed = false
    private let hourHeight: CGFloat = 80
    private var calendar: Calendar { ScheduleCalendarLayout.calendar }
    private var entries: [ScheduleEntry] { model.scheduleEntries(on: date) }
    private var workingRange: Range<Int>? { model.timelineRange(on: date) }
    private var firstMinute: Int { workingRange?.lowerBound ?? 0 }
    /// Regular breaks: gaps between the day's work intervals (or the classic lunch break).
    private var regularBreaks: [Range<Int>] { model.regularBreaks(on: date) }
    /// The quick-create draft for this day, drawn as a dashed "ghost" block.
    private var ghost: TimelineDraft? {
        guard let draft = model.timelineDraft, calendar.isDate(draft.day, inSameDayAs: date) else { return nil }
        return draft
    }
    static let breakFill = Color(hex: 0xECEEEA)
    static let breakStripe = Color(hex: 0xB9C0C5)

    private var timeMarkers: [Int] {
        guard let range = workingRange, range.lowerBound < range.upperBound else { return [] }
        return [range.lowerBound] + Array(stride(from: (range.lowerBound / 60 + 1) * 60, to: range.upperBound, by: 60)) + [range.upperBound]
    }
    private var placements: [ScheduleCalendarLayout.Placement] { day.placements }

    /// Everything the timeline draws for this day, computed once per render:
    /// the per-slot ForEach closures would otherwise rebuild entries and hours hundreds of times.
    private struct Day {
        var entries: [UUID: ScheduleEntry] = [:]
        var first = 0, last = 0
        var breaks: [Range<Int>] = []
        var markers: [Int] = []
        var placements: [ScheduleCalendarLayout.Placement] = []
        var slots: [Int] { Array(stride(from: first, to: last, by: 15)) }
    }

    private var day: Day {
        guard let range = workingRange else { return Day() }
        let entries = self.entries
        var day = Day(entries: Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                      first: range.lowerBound, last: range.upperBound)
        day.breaks = regularBreaks.filter { $0.upperBound > day.first && $0.lowerBound < day.last }
        day.markers = day.first < day.last
            ? [day.first] + Array(stride(from: (day.first / 60 + 1) * 60, to: day.last, by: 60)) + [day.last] : []
        day.placements = ScheduleCalendarLayout.placements(
            entries.compactMap { entry in
                let parts = entry.time.split(separator: ":").compactMap { Int($0) }
                guard parts.count == 2 else { return nil }
                let originalStart = parts[0] * 60 + parts[1]
                let start = max(day.first, originalStart)
                let end = min(day.last, originalStart + entry.durationMinutes)
                guard end > start else { return nil }
                return .init(id: entry.id, start: start, duration: end - start)
            })
        return day
    }

    private var showsThisDay: Bool { calendar.isDate(date, inSameDayAs: model.scheduleDate) }

    var body: some View {
        VStack(spacing: 0) {
            Text(ScheduleCalendarFormatting.fullDate(date))
                .font(AppFont.cardTitle).foregroundColor(AppColor.ink)
                .padding(.vertical, 12)
            if session.usesBackend && !model.hasLoadedDay(date) && model.dayLoadFailed != BackendDate.day(date) {
                ProgressView()
                    .tint(AppColor.brand)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
            if model.isDayClosed(date) {
                Text(Strings.Schedule.dayClosedNotice).font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary).padding()
            } else if model.bookingHours.range(on: date) == nil {
                // A day off by the work schedule: there is nothing to reopen here.
                VStack(spacing: 12) {
                    Text(Strings.Schedule.dayOffNotice).font(AppFont.body)
                        .foregroundColor(AppColor.textSecondary).multilineTextAlignment(.center)
                    WorkScheduleButton()
                }
                .padding()
            } else if entries.isEmpty {
                Text(Strings.Schedule.noAppointmentsTitle).font(.caption)
                    .foregroundColor(AppColor.textSecondary).padding(.bottom, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(Set(profile.draft.intervals(on: date).map(\.workplaceId))), id: \.self) { workplaceId in
                            if let place = profile.draft.workplaces?.first(where: { $0.id == workplaceId }) {
                                Text("\(Strings.Registration.address): \(place.label)")
                                    .font(.caption).foregroundColor(AppColor.textSecondary).padding(.horizontal)
                            }
                        }
                        if workingRange != nil { timeline(day) }
                        // Nothing to close on a day off; a closed day can be reopened.
                        if model.isDayClosed(date) || model.bookingHours.range(on: date) != nil { closeDayButton }
                    }
                    // While the create sheet is open, room below the last hour lets a
                    // late ghost scroll up above the sheet; gone once it closes.
                    .padding(.bottom, ghost == nil ? 0 : 300)
                    .background {
                        TimelineDayPan(isEnabled: isActive && !daySettling && model.timelineDraft == nil) { translation in
                            guard isActive else { return }
                            onDrag(translation)
                        } onEnd: { translation, velocity in
                            guard isActive else { return }
                            onDragEnd(translation, velocity)
                        }
                    }
                }
                .onAppear {
                    scrollToStart(proxy)
                    guard model.timelineQuickCreate, showsThisDay else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { quickCreate() }
                }
                .onChange(of: calendar.startOfDay(for: model.scheduleDate)) { newDay in
                    guard calendar.isDate(date, inSameDayAs: newDay) else { return }
                    scrollToStart(proxy)
                }
                .onChange(of: todayTick) { _ in
                    guard showsThisDay else { return }
                    scrollToStart(proxy)
                }
                .onChange(of: model.timelineQuickCreate) { requested in
                    guard requested, showsThisDay else { return }
                    quickCreate()
                }
                // Keep the ghost above the sheet, and bring a new block into view.
                .onChange(of: ghost?.start) { start in
                    guard let start, showsThisDay else { return }
                    scroll(to: start, proxy: proxy, lead: 15)
                }
                .onChange(of: ghost?.open) { _ in
                    guard let start = ghost?.start, showsThisDay else { return }
                    scroll(to: start, proxy: proxy, lead: 15)
                }
                .onChange(of: model.timelineHighlight) { id in
                    guard let id, showsThisDay, let placement = placements.first(where: { $0.id == id }) else { return }
                    scroll(to: placement.item.start, proxy: proxy)
                }
            }
            }
        }
        .accessibilityHidden(!isActive)
        .allowsHitTesting(isActive)
    }

    /// Tap on a free spot: start rounded down to 15 minutes, 60 minutes by default.
    private func openDraft(start: Date) {
        let minute = BookingCalendar.minuteOfDay(start)
        guard !model.timelineIsPast(date, minute: minute),
              let hours = model.bookingHours.range(on: date),
              hours.contains(minute), !model.isDayClosed(date) else { return }
        if profile.draft.workIntervals != nil && profile.draft.workplace(at: start, minutes: 1) == nil { return }
        // A tap on an occupied slot does nothing.
        guard model.timelineConflicts(on: date, start: minute, end: minute + 15).isEmpty else { return }
        model.openTimelineDraft(day: date, start: minute)
    }

    /// "+" in the header: the next free hour from 12:00 on the selected day.
    private func quickCreate() {
        guard model.timelineQuickCreate, showsThisDay else { return }
        model.timelineQuickCreate = false
        guard !model.isDayClosed(date), let start = model.firstFreeTimelineStart(on: date) else { return }
        model.openTimelineDraft(day: date, start: start)
    }

    /// Scrolls so the hour line `lead` minutes above `minute` sits at the top.
    private func scroll(to minute: Int, proxy: ScrollViewProxy, lead: Int = 60) {
        let target = max(firstMinute, minute - lead)
        let anchor = firstMinute + (target - firstMinute) / 15 * 15
        withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(Self.anchorID(anchor), anchor: .top) }
    }

    private static func anchorID(_ minute: Int) -> String { "timeline-\(minute)" }

    private func timeline(_ day: Day) -> some View {
        GeometryReader { geometry in
            let contentWidth = max(1, geometry.size.width - 62)
            ZStack(alignment: .topLeading) {
                // Laid-out (not offset) 15-minute anchors at each hour label's top, so `scrollTo` lands on real positions.
                VStack(spacing: 0) {
                    ForEach(day.slots, id: \.self) { minute in
                        Color.clear.frame(height: CGFloat(min(15, day.last - minute)) / 60 * hourHeight).id(Self.anchorID(minute))
                    }
                }
                .allowsHitTesting(false)
                // Capture the actual finger position in the timeline's coordinate
                // space. Event buttons remain above this layer and open details.
                ForEach(day.slots, id: \.self) { minute in
                    if let start = BookingCalendar.date(on: date, minute: minute) {
                        let slotTop = 8 + CGFloat(minute - day.first) / 60 * hourHeight
                        let slotHeight = CGFloat(min(15, day.last - minute)) / 60 * hourHeight
                        Color.clear
                            .frame(width: contentWidth, height: slotHeight)
                            .contentShape(Rectangle())
                            .gesture(
                                TapGesture().onEnded { openDraft(start: start) }
                            )
                            .offset(x: 56, y: slotTop)
                            .accessibilityElement()
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { openDraft(start: start) }
                            .accessibilityLabel(
                                "\(BookingCalendar.time(start)), \(Strings.Schedule.addAppointment), \(Strings.Schedule.addBreak)"
                            )
                    }
                }
                // Regular breaks as grey bands behind the hour lines.
                ForEach(day.breaks, id: \.lowerBound) { gap in
                    let start = max(gap.lowerBound, day.first), end = min(gap.upperBound, day.last)
                    Text(Strings.Schedule.breakLabel)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                        .padding(.leading, 9)
                        .padding(.top, 4)
                        .frame(width: contentWidth, height: CGFloat(end - start) / 60 * hourHeight, alignment: .topLeading)
                        .background(Self.breakFill)
                        .offset(x: 56, y: 8 + CGFloat(start - day.first) / 60 * hourHeight)
                        .allowsHitTesting(false)
                }
                ForEach(day.markers, id: \.self) { minute in
                    HStack(spacing: 8) {
                        Text(String(format: "%02d:%02d", minute / 60, minute % 60)).font(
                            .system(size: 11, weight: .medium)
                        )
                        .foregroundColor(AppColor.textSecondary).frame(width: 46, alignment: .trailing)
                        Rectangle().fill(AppColor.textMuted.opacity(0.25)).frame(height: 1)
                    }
                    .frame(height: 16)
                    .offset(y: CGFloat(minute - day.first) / 60 * hourHeight)
                    .allowsHitTesting(false)
                }
                ForEach(day.placements) { position in
                    if let entry = day.entries[position.id] {
                        let width = contentWidth / CGFloat(position.columns)
                        let height = CGFloat(position.item.end - position.item.start) / 60 * hourHeight
                        Button {
                            selectedEntry = entry
                        } label: {
                            // Name over "10:15 – 10:45 · Service"; a 15-minute block fits one line.
                            Group {
                                if height >= 30 || entry.details.isEmpty {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(entry.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                                        if !entry.details.isEmpty { Text(entry.details).font(.system(size: 10.5)).lineLimit(height >= 52 ? 2 : 1) }
                                    }
                                } else {
                                    (Text(entry.title).font(.system(size: 11, weight: .semibold)) + Text("  " + entry.details).font(.system(size: 10)))
                                        .lineLimit(1)
                                }
                            }
                            .padding(.leading, 9)
                            .padding(.trailing, 5)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: height >= 30 ? .topLeading : .leading)
                            .padding(.top, height >= 30 ? 4 : 0)
                            .foregroundColor(entry.isBreak ? AppColor.textSecondary : ServicePalette.display(entry.serviceColor))
                            .background(entry.isBreak ? Self.breakFill : ServicePalette.display(entry.serviceColor).opacity(0.12))
                            .overlay(alignment: .leading) {
                                Rectangle().fill(entry.isBreak ? Self.breakStripe : ServicePalette.display(entry.serviceColor)).frame(width: 3)
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 6))
                            .overlay(alignment: .topTrailing) {
                                if model.timelineHighlight == entry.id {
                                    Text(L("timeline.newBadge"))
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(AppColor.brand))
                                        .padding(5)
                                        .transition(.opacity)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .frame(width: max(1, width - 4), height: max(2, height - 2))
                        .modifier(NewBlockGlow(active: model.timelineHighlight == entry.id))
                        .offset(
                            x: 56 + CGFloat(position.column) * width,
                            y: 8 + CGFloat(position.item.start - day.first) / 60 * hourHeight
                        )
                        .accessibilityLabel(
                            "\(entry.time), \(entry.title), \(Strings.Common.minutesShort(entry.durationMinutes))")
                    }
                }
                if let ghost, ghost.start < day.last {
                    let start = max(ghost.start, day.first), end = min(ghost.end, day.last)
                    Text("\(TimelineFormat.time(ghost.start)) – \(TimelineFormat.time(ghost.end))")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(AppColor.brandTintText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(width: max(1, contentWidth - 2), height: max(14, CGFloat(end - start) / 60 * hourHeight - 2), alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(AppColor.brand.opacity(0.08)))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AppColor.brand, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
                        .offset(x: 58, y: 8 + CGFloat(start - day.first) / 60 * hourHeight + 1)
                        .allowsHitTesting(false)
                        .animation(.easeInOut(duration: 0.25), value: ghost)
                        .transition(.opacity)
                }
                TimelineView(.periodic(from: .now, by: 60)) { context in
                    if calendar.isDate(date, inSameDayAs: context.date) {
                        let minute =
                            calendar.component(.hour, from: context.date) * 60
                            + calendar.component(.minute, from: context.date)
                        if minute >= day.first && minute < day.last {
                            HStack(spacing: 0) {
                                Circle().fill(AppColor.brand).frame(width: 6, height: 6)
                                Rectangle().fill(AppColor.brand).frame(height: 1)
                            }
                            .offset(x: 52, y: 8 + CGFloat(minute - day.first) / 60 * hourHeight)
                            .frame(width: contentWidth)
                            .allowsHitTesting(false)
                        }
                    }
                }
            }
        }
        .frame(height: CGFloat(day.last - day.first) / 60 * hourHeight + 24)
        .padding(.horizontal, 8)
    }

    /// Closing a day stops new bookings on it; existing ones stay.
    private var closeDayButton: some View {
        let closed = model.isDayClosed(date)
        return Button(closed ? Strings.Schedule.reopenDayButton : Strings.Schedule.closeDayButton) {
            if closed {
                Task { closeDayFailed = !(await model.saveDayClosed(date, closed: false)) }
            } else {
                confirmCloseDay = true
            }
        }
        .buttonStyle(AppButtonStyle(variant: .destructive))
        .disabled(session.isBusy)
        .padding(.horizontal, Spacing.lg)
        .padding(.top, 8)
        .alert(Strings.Schedule.closeDayConfirmTitle, isPresented: $confirmCloseDay) {
            Button(Strings.Schedule.closeDayButton, role: .destructive) {
                Task { closeDayFailed = !(await model.saveDayClosed(date, closed: true)) }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: {
            Text(Strings.Schedule.closeDayMessage(date: BookingCalendar.display(date, date: .abbreviated, time: .omitted)))
        }
        .alert(L("backend.errorTitle"), isPresented: $closeDayFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }

    private func scrollToStart(_ proxy: ScrollViewProxy) {
        guard workingRange != nil else { return }
        let focused = placements.first { $0.id == model.timelineHighlight }?.item.start
        let target = max(firstMinute, (focused ?? placements.map(\.item.start).min() ?? firstMinute) - (focused == nil ? 60 : 15))
        let marker = timeMarkers.last(where: { $0 <= target }) ?? firstMinute
        DispatchQueue.main.async { proxy.scrollTo(Self.anchorID(marker), anchor: .top) }
    }
}

/// Claims a horizontal pan on the day's vertical scroll view, and lets a vertical pan scroll the hours.
private struct TimelineDayPan: UIViewRepresentable {
    var isEnabled: Bool
    var onChange: (CGFloat) -> Void
    var onEnd: (CGFloat, CGFloat) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> Host {
        let view = Host()
        view.coordinator = context.coordinator
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ uiView: Host, context: Context) {
        context.coordinator.isEnabled = isEnabled
        context.coordinator.onChange = onChange
        context.coordinator.onEnd = onEnd
        uiView.coordinator = context.coordinator
        uiView.attachIfNeeded()
    }

    static func dismantleUIView(_ uiView: Host, coordinator: Coordinator) {
        coordinator.detach()
    }

    final class Host: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attachIfNeeded()
            // The hosting scroll view can appear one turn after this view joins the hierarchy.
            DispatchQueue.main.async { [weak self] in self?.attachIfNeeded() }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            attachIfNeeded()
        }

        func attachIfNeeded() {
            guard let coordinator else { return }
            var view: UIView? = self
            while let current = view {
                if let scroll = current as? UIScrollView, scroll !== self {
                    coordinator.attach(to: scroll)
                    return
                }
                view = current.superview
            }
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEnabled = true
        var onChange: (CGFloat) -> Void = { _ in }
        var onEnd: (CGFloat, CGFloat) -> Void = { _, _ in }
        private weak var scrollView: UIScrollView?
        private var pan: UIPanGestureRecognizer?

        func attach(to scrollView: UIScrollView) {
            // Keep a recognizer that is already on this scroll view; replacing it mid-drag would drop the finger.
            if pan?.view === scrollView {
                self.scrollView = scrollView
                return
            }
            detach()
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
            pan.delegate = self
            pan.name = "timeline-day-pan"
            scrollView.addGestureRecognizer(pan)
            self.pan = pan
            self.scrollView = scrollView
        }

        func detach() {
            if let pan { pan.view?.removeGestureRecognizer(pan) }
            pan = nil
            scrollView = nil
        }

        @objc private func panned(_ gesture: UIPanGestureRecognizer) {
            let container = gesture.view?.window ?? gesture.view
            let translation = gesture.translation(in: container).x
            let velocity = gesture.velocity(in: container).x
            switch gesture.state {
            case .changed: onChange(translation)
            case .ended: onEnd(translation, velocity)
            case .cancelled: onEnd(0, 0)
            default: break
            }
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard isEnabled, let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            false
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other === scrollView?.panGestureRecognizer
        }
    }
}

/// About 2.6 s after creation: a green ring and glow, slightly enlarged.
struct NewBlockGlow: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        content
            .overlay(RoundedRectangle(cornerRadius: 7).stroke(AppColor.brand.opacity(active ? 0.45 : 0), lineWidth: 3).padding(-1.5))
            .shadow(color: AppColor.brand.opacity(active ? 0.28 : 0), radius: 14, y: 10)
            .scaleEffect(active ? 1.015 : 1)
            .animation(.spring(response: 0.45, dampingFraction: 0.6), value: active)
    }
}
