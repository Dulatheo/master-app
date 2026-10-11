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
