import SwiftUI

/// Registration step 2: specialization, experience, portfolio.
struct MyWorkView: View {
    @EnvironmentObject private var appState: AppState
    @State private var experienceIndex: Int?
    @State private var activeSheet: WorkSheet?

    private enum WorkSheet: Identifiable {
        case picker
        case custom
        var id: Int { hashValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Button(Strings.Registration.back) {
                    appState.go(to: .aboutYou)
                }
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
                .padding(.top, Spacing.sm)

                Text(Strings.Registration.myWorkTitle)
                    .font(AppFont.screenTitle)
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 20)

                Text(Strings.Registration.myWorkSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                Card {
                    VStack(spacing: 0) {
                        FormDisclosureRow(
                            label: Strings.Registration.specialization,
                            value: appState.specialization ?? Strings.Registration.specializationPlaceholder,
                            isPlaceholder: appState.specialization == nil
                        ) {
                            activeSheet = .picker
                        }
                        CardRowDivider()
                        experienceSection
                    }
                }

                portfolioCard
                    .padding(.top, 12)

                Spacer(minLength: Spacing.xl)

                PrimaryButton(title: Strings.Registration.next, style: .brand) {
                    appState.go(to: .workplace)
                }
                ProgressDots(total: 5, currentIndex: 1)
                    .frame(maxWidth: .infinity)
                    .padding(.top, Spacing.base)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                specializationPickerSheet
            case .custom:
                customSpecializationSheet
            }
        }
    }

    private var experienceSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.Registration.yearsOfExperience)
            HStack(spacing: 7) {
                ForEach(Array(RegistrationMocks.experienceOptions.enumerated()), id: \.offset) { index, label in
                    PillChip(title: label, isSelected: experienceIndex == index) {
                        experienceIndex = index
                    }
                }
            }
        }
        .padding(.vertical, 14)
    }

    private var portfolioCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 11) {
                EyebrowText(text: Strings.Registration.portfolioTitle)
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                        .foregroundColor(Color(hex: 0xCBD8D3))
                        .aspectRatio(1, contentMode: .fit)
                        .overlay(
                            VStack(spacing: 3) {
                                Image(systemName: "plus")
                                    .font(.system(size: 20))
                                Text(Strings.Registration.portfolioAdd)
                                    .font(.system(size: 10.5, weight: .semibold))
                            }
                            .foregroundColor(AppColor.brand)
                        )

                    portfolioPlaceholderTile(label: Strings.Registration.portfolioWorkSample)
                    portfolioPlaceholderTile(label: Strings.Registration.portfolioDiploma)
                }
                Text(Strings.Registration.portfolioHint)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
            }
        }
    }

    private func portfolioPlaceholderTile(label: String) -> some View {
        RoundedRectangle(cornerRadius: Radius.tile, style: .continuous)
            .fill(AppColor.placeholderStripeLighter)
            .aspectRatio(1, contentMode: .fit)
            .overlay(
                Text(label)
                    .font(.system(size: 9, design: .monospaced))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(6),
                alignment: .bottom
            )
    }

    private var specializationPickerSheet: some View {
        BottomSheetContainer(
            title: Strings.Registration.specializationSheetTitle,
            subtitle: Strings.Registration.specializationSheetSubtitle
        ) {
            VStack(spacing: Spacing.sm) {
                ForEach(RegistrationMocks.specializations + appState.customSpecializations, id: \.self) { option in
                    SheetOptionRow(title: option, isSelected: appState.specialization == option) {
                        appState.specialization = option
                        activeSheet = nil
                    }
                }
                Button {
                    activeSheet = .custom
                } label: {
                    Text(Strings.Registration.addCustomOption)
                        .font(AppFont.rowTitle)
                        .foregroundColor(AppColor.brand)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                .foregroundColor(Color(hex: 0xCBD8D3))
                        )
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var customSpecializationSheet: some View {
        CustomValueSheet(
            title: Strings.Registration.customSpecializationTitle,
            placeholder: Strings.Registration.customSpecializationPlaceholder
        ) { value in
            appState.customSpecializations.append(value)
            appState.specialization = value
            activeSheet = nil
        }
    }
}

#Preview {
    MyWorkView().environmentObject(AppState())
}
