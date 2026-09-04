import SwiftUI

/// Registration step 5 (final): work days, hours, break, timezone.
struct WorkingHoursView: View {
    @EnvironmentObject private var appState: AppState

    @State private var selectedWeekdays: Set<Int> = [0, 1, 2, 3, 4]
    @State private var workStart = Self.time(10, 0)
    @State private var workEnd = Self.time(20, 0)
    @State private var breakStart = Self.time(14, 0)
    @State private var breakEnd = Self.time(15, 0)
    @State private var editingHours: HoursSheet?

    private enum HoursSheet: Identifiable {
        case working
        case breakTime
        var id: Int { hashValue }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()

    private static func time(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: Date()) ?? Date()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(Strings.Registration.back) {
                    appState.go(to: .myServices)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, Spacing.sm)

                Text(Strings.Registration.workingHoursTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 20)

                Text(Strings.Registration.workingHoursSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                weekdayGrid
                    .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    Button {
                        editingHours = .working
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            EyebrowText(text: Strings.Registration.workingHours)
                            timeRangeText(workStart, workEnd)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    HStack {
                        VStack(alignment: .leading, spacing: 4) {
                            EyebrowText(text: Strings.Registration.timezone)
                            Text(Strings.Registration.timezoneValue)
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(AppColor.ink)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(AppColor.textMuted)
                    }
                }
                .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    Button {
                        editingHours = .breakTime
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                EyebrowText(text: Strings.Registration.breakTime)
                                timeRangeText(breakStart, breakEnd)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(AppColor.textMuted)
                        }
                    }
                    .buttonStyle(.plain)
                }

                Spacer(minLength: Spacing.xl)

                promoBanner
                    .padding(.bottom, Spacing.md)

                PrimaryButton(title: Strings.Registration.done, style: .dark) {
                    appState.go(to: .home)
                }
                ProgressDots(total: 5, currentIndex: 4)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(item: $editingHours) { sheet in
            switch sheet {
            case .working:
                timeRangeSheet(title: Strings.Registration.workingHours, start: $workStart, end: $workEnd)
            case .breakTime:
                timeRangeSheet(title: Strings.Registration.breakTime, start: $breakStart, end: $breakEnd)
            }
        }
    }

    private func timeRangeText(_ start: Date, _ end: Date) -> some View {
        HStack(spacing: 10) {
            Text(Self.timeFormatter.string(from: start))
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text("—")
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AppColor.textMuted)
            Text(Self.timeFormatter.string(from: end))
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(AppColor.ink)
        }
    }

    private var weekdayGrid: some View {
        HStack(spacing: 6) {
            ForEach(Array(RegistrationMocks.weekdaySymbols.enumerated()), id: \.offset) { index, label in
                let isSelected = selectedWeekdays.contains(index)
                Button {
                    if isSelected {
                        selectedWeekdays.remove(index)
                    } else {
                        selectedWeekdays.insert(index)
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

    private func timeRangeSheet(title: String, start: Binding<Date>, end: Binding<Date>) -> some View {
        BottomSheetContainer(title: title) {
            VStack(spacing: Spacing.base) {
                HStack(spacing: Spacing.base) {
                    VStack(spacing: 6) {
                        EyebrowText(text: Strings.Registration.startTime)
                        DatePicker("", selection: start, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                    }
                    VStack(spacing: 6) {
                        EyebrowText(text: Strings.Registration.endTime)
                        DatePicker("", selection: end, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                    }
                }
                PrimaryButton(title: Strings.Registration.done, style: .brand) {
                    editingHours = nil
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var promoBanner: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.Registration.promoTitle.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(AppColor.brand)
                Text(Strings.Registration.promoSubtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: 0x3F4A45))
            }
        }
    }
}

#Preview {
    WorkingHoursView().environmentObject(AppState())
}
