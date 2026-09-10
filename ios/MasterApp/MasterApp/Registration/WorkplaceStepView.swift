import SwiftUI

/// Registration step 3 content: workplace address.
struct WorkplaceStepView: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.workplaceTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)

                Text(Strings.Registration.workplaceSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                Card {
                    VStack(spacing: 0) {
                        FormFieldRow(label: Strings.Registration.city, text: $appState.registrationDraft.city, placeholder: Strings.Registration.cityPlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.region, text: $appState.registrationDraft.region, placeholder: Strings.Registration.regionPlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.address, text: $appState.registrationDraft.address, placeholder: Strings.Registration.addressPlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.apartment, text: $appState.registrationDraft.apartment, placeholder: Strings.Registration.apartmentPlaceholder)
                        CardRowDivider()
                        HStack(spacing: 14) {
                            FormFieldRow(label: Strings.Registration.floor, text: $appState.registrationDraft.floor, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
                            FormFieldRow(label: Strings.Registration.entrance, text: $appState.registrationDraft.entrance, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
                        }
                    }
                }

                notesCard
                    .padding(.top, 12)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
    }

    private var notesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 7) {
                EyebrowText(text: Strings.Registration.additionalInfo)
                ZStack(alignment: .topLeading) {
                    if appState.registrationDraft.additionalInfo.isEmpty {
                        Text(Strings.Registration.additionalInfoPlaceholder)
                            .font(.system(size: 14.5))
                            .foregroundColor(AppColor.textMuted)
                            .padding(.top, 8)
                    }
                    TextEditor(text: $appState.registrationDraft.additionalInfo)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(AppColor.ink)
                        .scrollContentBackground(.hidden)
                        .frame(height: 72)
                }
            }
        }
    }
}

#Preview {
    WorkplaceStepView().environmentObject(AppState())
}
