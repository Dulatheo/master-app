import SwiftUI

/// Registration step 4 (final) content: work days, hours and break. The
/// "Done" button and progress dots live once in `RegistrationView`, not
/// here. Ranges open a From/To wheel sheet so end cannot precede start.
/// Hours can be set once for every day or separately per weekday.
struct WorkingHoursStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var activeSheet: HoursSheet?

    private enum HoursSheet: Identifiable {
        case work
        case breakTime
        case day(Int)
        var id: Int {
            switch self {
            case .work: return -1
            case .breakTime: return -2
            case .day(let weekday): return weekday
            }
        }
    }

    private var customDays: Binding<Bool> {
        Binding(
            get: { !appState.registrationDraft.dayHours.isEmpty },
            set: { enabled in
                let draft = appState.registrationDraft
                appState.registrationDraft.dayHours = enabled
                    ? Dictionary(uniqueKeysWithValues: (0..<7).map { ($0, DayHours(start: draft.workStart, end: draft.workEnd)) })
                    : [:]
            }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.workingHoursSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                weekdayGrid
                    .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    VStack(alignment: .leading, spacing: 6) {
                        Toggle(Strings.Registration.customDayHours, isOn: customDays)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(AppColor.ink)
                            .tint(AppColor.brand)
                        Text(Strings.Registration.customDayHoursHint)
                            .font(.system(size: 12.5))
                            .foregroundColor(AppColor.textSecondary)
                    }
                    .padding(.vertical, 12)
                }
                .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    if customDays.wrappedValue {
                        dayRows
                    } else {
                        FormDisclosureRow(
                            label: Strings.Registration.workingHours,
                            value: formattedRange(start: appState.registrationDraft.workStart, end: appState.registrationDraft.workEnd)
                        ) {
                            activeSheet = .work
                        }
                    }
                }
                .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    FormDisclosureRow(
                        label: Strings.Registration.breakTime,
                        value: formattedRange(
                            start: appState.registrationDraft.breakStart,
                            end: appState.registrationDraft.breakEnd
                        )
                    ) {
                        activeSheet = .breakTime
                    }
                }

                Label(Strings.Registration.hoursLaterHint, systemImage: "info.circle")
                    .font(.system(size: 12.5))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .work:
                TimeRangeSheet(
                    title: Strings.Registration.workingHours,
                    start: appState.registrationDraft.workStart,
                    end: appState.registrationDraft.workEnd
                ) { start, end in
                    appState.registrationDraft.workStart = start
                    appState.registrationDraft.workEnd = end
                }
            case .breakTime:
                TimeRangeSheet(
                    title: Strings.Registration.breakTime,
                    start: appState.registrationDraft.breakStart,
                    end: appState.registrationDraft.breakEnd
                ) { start, end in
                    appState.registrationDraft.breakStart = start
                    appState.registrationDraft.breakEnd = end
                }
            case .day(let weekday):
                let hours = appState.registrationDraft.hours(on: weekday)
                TimeRangeSheet(
                    title: RegistrationMocks.weekdaySymbols[weekday],
                    start: hours.start,
                    end: hours.end
                ) { start, end in
                    appState.registrationDraft.dayHours[weekday] = DayHours(start: start, end: end)
                }
            }
        }
    }

    private var dayRows: some View {
        let weekdays = appState.registrationDraft.selectedWeekdays.sorted()
        return VStack(spacing: 0) {
            ForEach(weekdays, id: \.self) { weekday in
                let hours = appState.registrationDraft.hours(on: weekday)
                FormDisclosureRow(label: RegistrationMocks.weekdaySymbols[weekday], value: formattedRange(start: hours.start, end: hours.end)) {
                    activeSheet = .day(weekday)
                }
                if weekday != weekdays.last { CardRowDivider() }
            }
            if weekdays.isEmpty {
                Text(Strings.More.hoursValidationHint)
                    .font(.system(size: 12.5))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.vertical, 14)
            }
        }
    }

    private func formattedRange(start: Date, end: Date) -> String {
        "\(Self.timeFormatter.string(from: start)) — \(Self.timeFormatter.string(from: end))"
    }

    private var weekdayGrid: some View {
        HStack(spacing: 6) {
            ForEach(Array(RegistrationMocks.weekdaySymbols.enumerated()), id: \.offset) { index, label in
                let isSelected = appState.registrationDraft.selectedWeekdays.contains(index)
                Button {
                    if isSelected {
                        appState.registrationDraft.selectedWeekdays.remove(index)
                    } else {
                        appState.registrationDraft.selectedWeekdays.insert(index)
                    }
                } label: {
                    Text(label)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(isSelected ? .white : AppColor.textMuted)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(isSelected ? AppColor.brand : AppColor.screenBackground)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

#Preview {
    WorkingHoursStepView().environmentObject(AppState())
}

struct WorkplaceIntervalsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: WorkInterval?
    private var places: [Workplace] { appState.registrationDraft.workplaces ?? [] }
    private var sortedIntervals: [WorkInterval] {
        (appState.registrationDraft.workIntervals ?? []).sorted { a, b in
            if a.date != b.date { return (a.date ?? "") < (b.date ?? "") }
            if a.weekday != b.weekday { return a.weekday < b.weekday }
            return a.start < b.start
        }
    }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                Text(L("places.intervals")).font(AppFont.rowTitle)
                Text(L("places.weekly") + " / " + L("places.date")).foregroundColor(AppColor.textSecondary)
                ForEach(sortedIntervals) { interval in
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(intervalTitle(interval))
                            Text(places.first { $0.id == interval.workplaceId }?.label ?? "").foregroundColor(AppColor.textSecondary)
                            HStack {
                                Button(L("registration.editService")) { editing=interval }
                                Spacer()
                                Button(L("places.removeInterval"), role: .destructive) { appState.registrationDraft.workIntervals?.removeAll { $0.id == interval.id } }
                            }
                        }
                    }
                }
                PrimaryButton(title: L("places.addInterval"), style: places.isEmpty ? .disabled : .brand) {
                    if let id=appState.registrationDraft.defaultWorkplaceId ?? places.first?.id { editing=WorkInterval(workplaceId:id) }
                }
            }.padding(Spacing.lg)
        }
        .sheet(item: $editing) { interval in
            WorkIntervalForm(initial: interval, places: places, all: appState.registrationDraft.workIntervals ?? []) { updated in
                if let index=appState.registrationDraft.workIntervals?.firstIndex(where: { $0.id==updated.id }) { appState.registrationDraft.workIntervals?[index]=updated }
                else { appState.registrationDraft.workIntervals=(appState.registrationDraft.workIntervals ?? [])+[updated] }
            }
        }
    }
}
private func weekdayName(_ value: Int) -> String {
    let formatter=DateFormatter()
    return formatter.weekdaySymbols[(value+1)%7]
}
private func time(_ minute: Int) -> String { String(format:"%02d:%02d",minute/60,minute%60) }
private struct WorkIntervalForm: View {
    @Environment(\.dismiss) private var dismiss
    @State private var interval: WorkInterval
    let places: [Workplace]
    let all: [WorkInterval]
    let onSave: (WorkInterval)->Void
    init(initial: WorkInterval, places: [Workplace], all: [WorkInterval], onSave: @escaping (WorkInterval)->Void) {
        _interval=State(initialValue:initial); self.places=places;self.all=all;self.onSave=onSave
    }
    private var overlaps: Bool {
        all.contains { $0.id != interval.id && (interval.date != nil ? $0.date == interval.date : $0.date == nil && $0.weekday == interval.weekday)
            && $0.start < interval.end && interval.start < $0.end }
    }
    private func timeBinding(_ start: Bool) -> Binding<Date> {
        Binding(get:{ BookingCalendar.date(on: Date(), minute:start ? interval.start : interval.end) ?? Date() },
                set:{ if start {interval.start=BookingCalendar.minuteOfDay($0)} else {let minute=BookingCalendar.minuteOfDay($0); interval.end=minute == 0 ? 1440 : minute} })
    }
    var body: some View {
        NavigationStack {
            Form {
                Toggle(L("places.date"), isOn:Binding(get:{interval.date != nil},set:{interval.date=$0 ? BackendDate.day(Date()) : nil}))
                if interval.date != nil {
                    DatePicker(L("places.date"),selection:Binding(get:{interval.date.flatMap(BackendDate.parseDay) ?? Date()},set:{interval.date=BackendDate.day($0)}),displayedComponents:.date)
                } else {
                    Picker(L("places.weekly"),selection:$interval.weekday) { ForEach(0..<7) { Text(weekdayName($0)).tag($0) } }
                }
                DatePicker(L("places.start"),selection:timeBinding(true),displayedComponents:.hourAndMinute)
                DatePicker(L("places.end"),selection:timeBinding(false),displayedComponents:.hourAndMinute)
                Picker(L("places.title"),selection:$interval.workplaceId) { ForEach(places) { Text($0.label).tag($0.id) } }
                if overlaps { Text(L("places.validation")).foregroundColor(.red) }
            }.navigationTitle(L("places.addInterval"))
                .toolbar { ToolbarItem(placement:.cancellationAction) { Button(Strings.Registration.cancel){dismiss()} } }
                .safeAreaInset(edge:.bottom) {
                    PrimaryButton(title:Strings.More.saveChanges,style:interval.end<=interval.start || overlaps ? .disabled : .brand) {onSave(interval);dismiss()}.padding(Spacing.lg)
                }
        }
    }
}


private func intervalTitle(_ interval: WorkInterval) -> String {
    let day = interval.date ?? weekdayName(interval.weekday)
    return day + " · " + time(interval.start) + "–" + time(interval.end)
}
