import SwiftUI

/// Registration step 5 (final) content: work days, hours, break, promo
/// banner. The "Done" button and progress dots live once in
/// `RegistrationView`, not here.
struct WorkingHoursStepView: View {
    @EnvironmentObject private var appState: AppState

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
                    timeRangeRow(
                        label: Strings.Registration.workingHours,
                        start: $appState.registrationDraft.workStart,
                        end: $appState.registrationDraft.workEnd
                    )
                }
                .padding(.bottom, 8)

                Card(radius: Radius.cardLarge) {
                    timeRangeRow(
                        label: Strings.Registration.breakTime,
                        start: $appState.registrationDraft.breakStart,
                        end: $appState.registrationDraft.breakEnd
                    )
                }

                promoBanner
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
    }

    private func timeRangeRow(label: String, start: Binding<Date>, end: Binding<Date>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            EyebrowText(text: label)
            HStack(spacing: 14) {
                DatePicker("", selection: start, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .tint(AppColor.brand)
                Text("—")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(AppColor.textMuted)
                DatePicker("", selection: end, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.compact)
                    .labelsHidden()
                    .tint(AppColor.brand)
                Spacer()
            }
        }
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
                    .foregroundColor(Color(hex: 0x3F4A45))
            }
        }
    }
}

#Preview {
    WorkingHoursStepView().environmentObject(AppState())
}
