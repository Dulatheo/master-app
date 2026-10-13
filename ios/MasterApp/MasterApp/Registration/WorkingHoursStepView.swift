import SwiftUI

/// Registration step 4 (final) content: work days, hours and break. The
/// "Done" button and progress dots live once in `RegistrationView`, not
/// here. Ranges open a From/To wheel sheet so end cannot precede start.
/// Hours can be set once for every day or separately per weekday.
struct WorkingHoursStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var activeSheet: HoursSheet?
    @State private var addressDay: Int?
    @State private var showingAddresses = false
    @State private var commonAddress: UUID?
    @State private var dayAddresses: [Int: UUID] = [:]
    @State private var loaded = false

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
                syncSchedule()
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

                Group {
                    if customDays.wrappedValue {
                        dayRows
                    } else {
                        Card(radius: Radius.cardLarge) {
                        FormDisclosureRow(
                            label: Strings.Registration.workingHours,
                            value: formattedRange(start: appState.registrationDraft.workStart, end: appState.registrationDraft.workEnd)
                        ) {
                            activeSheet = .work
                        }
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

                if !customDays.wrappedValue {
                    Card(radius: Radius.cardLarge) { addressRow(day: nil) }
                        .padding(.top, 8)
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
        .onAppear(perform: loadSchedule)
        .sheet(isPresented: $showingAddresses) {
            NavigationStack {
                List(appState.registrationDraft.workplaces ?? []) { place in
                    Button {
                        if let day = addressDay { dayAddresses[day] = place.id }
                        else { commonAddress = place.id }
                        syncSchedule(days: addressDay.map { Set([$0]) })
                        showingAddresses = false
                    } label: {
                        HStack {
                            Text(place.label).foregroundColor(AppColor.ink)
                            Spacer()
                            if place.id == selectedAddress(day: addressDay) { Image(systemName: "checkmark").foregroundColor(AppColor.brand) }
                        }
                    }
                }
                .navigationTitle(L("places.title"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { showingAddresses = false } } }
            }.tint(AppColor.brand)
        }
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
                    syncSchedule()
                }
            case .breakTime:
                TimeRangeSheet(
                    title: Strings.Registration.breakTime,
                    start: appState.registrationDraft.breakStart,
                    end: appState.registrationDraft.breakEnd
                ) { start, end in
                    appState.registrationDraft.breakStart = start
                    appState.registrationDraft.breakEnd = end
                    syncSchedule()
                }
            case .day(let weekday):
                let hours = appState.registrationDraft.hours(on: weekday)
                TimeRangeSheet(
                    title: RegistrationMocks.weekdaySymbols[weekday],
                    start: hours.start,
                    end: hours.end
                ) { start, end in
                    appState.registrationDraft.dayHours[weekday] = DayHours(start: start, end: end)
                    syncSchedule(days: [weekday])
                }
            }
        }
    }

    private var dayRows: some View {
        let weekdays = appState.registrationDraft.selectedWeekdays.sorted()
        return VStack(spacing: 12) {
            ForEach(weekdays, id: \.self) { weekday in
                let hours = appState.registrationDraft.hours(on: weekday)
                Card(radius: Radius.cardLarge) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(fullWeekdayName(weekday))
                            .font(AppFont.rowTitle)
                            .foregroundColor(AppColor.ink)
                            .padding(.bottom, 8)
                        FormDisclosureRow(label: L("newAppointment.time"), value: formattedRange(start: hours.start, end: hours.end)) {
                            activeSheet = .day(weekday)
                        }
                        CardRowDivider()
                        addressRow(day: weekday)
                    }
                }
            }
            if weekdays.isEmpty {
                Text(Strings.More.hoursValidationHint)
                    .font(.system(size: 12.5))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.vertical, 14)
            }
        }
    }

    private func fullWeekdayName(_ weekday: Int) -> String {
        let formatter = DateFormatter()
        let language = LocalizationManager.shared.currentLanguage
        let locale = language == .system ? Locale.current : Locale(identifier: language.rawValue)
        formatter.locale = locale
        return formatter.standaloneWeekdaySymbols[(weekday + 1) % 7].capitalized(with: locale)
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
                    syncSchedule(days: [index])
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

    private func selectedAddress(day: Int?) -> UUID? {
        let fallback = appState.registrationDraft.defaultWorkplaceId ?? appState.registrationDraft.workplaces?.first?.id
        return day.flatMap { dayAddresses[$0] } ?? commonAddress ?? fallback
    }

    private func addressRow(day: Int?) -> some View {
        let place = appState.registrationDraft.workplaces?.first { $0.id == selectedAddress(day: day) }
        return FormDisclosureRow(label: Strings.Registration.address, value: place?.label ?? L("places.empty")) {
            addressDay = day
            showingAddresses = true
        }
    }

    private func syncSchedule(days: Set<Int>? = nil) {
        let selected = appState.registrationDraft.selectedWeekdays
        let addresses = Dictionary(uniqueKeysWithValues: selected.compactMap { day -> (Int, UUID)? in
            guard let id = selectedAddress(day: customDays.wrappedValue ? day : nil) else { return nil }
            return (day, id)
        })
        appState.registrationDraft.updateWeeklyIntervals(addresses: addresses, days: days)
    }

    private func loadSchedule() {
        guard !loaded else { return }
        loaded = true
        let draft = appState.registrationDraft
        let weekly = (draft.workIntervals ?? []).filter { $0.date == nil }
        let groups = Dictionary(grouping: weekly, by: \.weekday)
        for (day, intervals) in groups {
            dayAddresses[day] = intervals.sorted { $0.start < $1.start }.first?.workplaceId
        }
        let addresses = Set(weekly.map(\.workplaceId))
        commonAddress = addresses.count == 1 ? addresses.first : draft.defaultWorkplaceId
        // Read existing hours without rewriting saved intervals merely by opening the screen.
        if !weekly.isEmpty {
            appState.registrationDraft.selectedWeekdays = Set(groups.keys)
            let ranges = groups.mapValues { entries in
                DayHours(start: RegistrationDraft.defaultTime(entries.map(\.start).min()! / 60, entries.map(\.start).min()! % 60),
                         end: RegistrationDraft.defaultTime(entries.map(\.end).max()! / 60 % 24, entries.map(\.end).max()! % 60))
            }
            let first = ranges[groups.keys.sorted().first!]!
            appState.registrationDraft.workStart = first.start
            appState.registrationDraft.workEnd = first.end
            let varies = ranges.values.contains { $0 != first } || addresses.count > 1 || !draft.dayHours.isEmpty
            appState.registrationDraft.dayHours = varies ? ranges : [:]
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
