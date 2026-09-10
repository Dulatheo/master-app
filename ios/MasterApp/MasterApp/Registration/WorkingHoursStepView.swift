import SwiftUI

/// Registration step 5 (final) content: work days, hours, break, promo
/// banner. The "Done" button and progress dots live once in
/// `RegistrationView`, not here. Working hours and break open a From/To
/// wheel sheet so the range is set in one place and end cannot precede start.
struct WorkingHoursStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var activeSheet: HoursSheet?

    private enum HoursSheet: Identifiable {
        case work
        case breakTime
        var id: Int { hashValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.workingHoursTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)

                Text(Strings.Registration.workingHoursSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 12)

                weekdayGrid
                    .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    FormDisclosureRow(
                        label: Strings.Registration.workingHours,
                        value: formattedRange(
                            start: appState.registrationDraft.workStart,
                            end: appState.registrationDraft.workEnd
                        )
                    ) {
                        activeSheet = .work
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

                promoBanner
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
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

    private var promoBanner: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Strings.Registration.promoTitle.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.1)
                    .foregroundColor(AppColor.brand)
                Text(Strings.Registration.promoSubtitle)
                    .font(.system(size: 12.5))
                    .foregroundColor(AppColor.promoText)
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return formatter
    }()
}

#Preview {
    WorkingHoursStepView().environmentObject(AppState())
}
