import SwiftUI

/// Registration step 3: workplace address.
struct WorkplaceView: View {
    @EnvironmentObject private var appState: AppState

    @State private var address = ""
    @State private var apartment = ""
    @State private var floor = ""
    @State private var entrance = ""
    @State private var additionalInfo = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(Strings.Registration.back) {
                    appState.go(to: .myWork)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, Spacing.sm)

                Text(Strings.Registration.workplaceTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 20)

                Text(Strings.Registration.workplaceSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                Card {
                    VStack(spacing: 0) {
                        FormFieldRow(label: Strings.Registration.address, text: $address, placeholder: Strings.Registration.addressPlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.apartment, text: $apartment, placeholder: Strings.Registration.apartmentPlaceholder)
                        CardRowDivider()
                        HStack(spacing: 14) {
                            FormFieldRow(label: Strings.Registration.floor, text: $floor, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
                            FormFieldRow(label: Strings.Registration.entrance, text: $entrance, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
                        }
                    }
                }

                notesCard
                    .padding(.top, 12)

                Spacer(minLength: Spacing.xl)

                PrimaryButton(title: Strings.Registration.next, style: .brand) {
                    appState.go(to: .myServices)
                }
                ProgressDots(total: 5, currentIndex: 2)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
    }

    private var notesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 7) {
                EyebrowText(text: Strings.Registration.additionalInfo)
                ZStack(alignment: .topLeading) {
                    if additionalInfo.isEmpty {
                        Text(Strings.Registration.additionalInfoPlaceholder)
                            .font(.system(size: 14.5))
                            .foregroundColor(AppColor.textMuted)
                            .padding(.top, 8)
                    }
                    TextEditor(text: $additionalInfo)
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
    WorkplaceView().environmentObject(AppState())
}
