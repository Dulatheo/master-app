import SwiftUI

/// Sheet presented from My Services for adding one service. Doesn't touch
/// `AppState.screen` -- dismissing it (Cancel or Save) just closes the
/// sheet, leaving whichever Registration step was showing underneath.
struct AddServiceView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State private var serviceName: String?
    @State private var duration: String?
    @State private var price: String = ""
    @State private var activeSheet: ServiceSheet?

    private enum ServiceSheet: Identifiable {
        case picker
        case customService
        case customDuration
        var id: Int { hashValue }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                topBar

                Card {
                    VStack(spacing: 0) {
                        FormDisclosureRow(
                            label: Strings.Registration.service,
                            value: serviceName ?? Strings.Registration.servicePlaceholder,
                            isPlaceholder: serviceName == nil
                        ) {
                            activeSheet = .picker
                        }
                        CardRowDivider()
                        durationSection
                    }
                }
                .padding(.top, 12)

                priceCard
                    .padding(.top, 12)

                Spacer(minLength: Spacing.xl)

                PrimaryButton(
                    title: Strings.Registration.saveService,
                    style: serviceName == nil ? .disabled : .dark
                ) {
                    saveService()
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                servicePickerSheet
            case .customService:
                customServiceSheet
            case .customDuration:
                customDurationSheet
            }
        }
    }

    private var topBar: some View {
        HStack {
            Button(Strings.Registration.cancel) {
                dismiss()
            }
            .font(.system(size: 13.5, weight: .medium))
            .foregroundColor(AppColor.textSecondary)

            Spacer()

            Text(Strings.Registration.addServiceTitle)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(AppColor.ink)

            Spacer()

            Text(Strings.Registration.cancel)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(.clear)
        }
        .padding(.top, Spacing.sm)
        .padding(.bottom, Spacing.sm)
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.Registration.duration)
            FlowLayout(spacing: 7) {
                ForEach(RegistrationMocks.durationOptions + appState.registrationDraft.customDurations, id: \.self) { option in
                    PillChip(title: option, isSelected: option == duration) {
                        duration = option
                    }
                }
                PillChip(title: Strings.Registration.customDuration, isSelected: false) {
                    activeSheet = .customDuration
                }
            }
        }
        .padding(.vertical, 14)
    }

    private var priceCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 8) {
                EyebrowText(text: Strings.Registration.price)
                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    TextField(
                        "",
                        text: $price,
                        prompt: Text("0").foregroundColor(AppColor.textMuted)
                    )
                    .keyboardType(.numberPad)
                    .font(.system(size: 22, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .onChange(of: price) { newValue in
                        let digits = newValue.filter(\.isNumber)
                        let formatted = Self.formatThousands(digits)
                        if formatted != price {
                            price = formatted
                        }
                    }
                    Text(Strings.Registration.currency)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(AppColor.textMuted)
                }
            }
        }
    }

    private static func formatThousands(_ digits: String) -> String {
        guard let value = Int(digits), value > 0 else { return "" }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = " "
        return formatter.string(from: NSNumber(value: value)) ?? digits
    }

    private var servicePickerSheet: some View {
        let options = (appState.registrationDraft.specialization.flatMap { RegistrationMocks.servicesBySpecialization[$0] } ?? [])
            + appState.registrationDraft.customServiceNames
        let subtitle = appState.registrationDraft.specialization.map { Strings.Registration.serviceSheetSubtitle(specialization: $0) }
            ?? Strings.Registration.serviceSheetSubtitleNoSpec

        return BottomSheetContainer(title: Strings.Registration.serviceSheetTitle, subtitle: subtitle) {
            VStack(spacing: Spacing.sm) {
                ForEach(options, id: \.self) { option in
                    SheetOptionRow(title: option, isSelected: serviceName == option) {
                        serviceName = option
                        activeSheet = nil
                    }
                }
                Button {
                    activeSheet = .customService
                } label: {
                    Text(Strings.Registration.addCustomOption)
                        .font(AppFont.rowTitle)
                        .foregroundColor(AppColor.brand)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                                .foregroundColor(AppColor.dashedBorder)
                        )
                }
            }
        }
        .presentationDetents([.medium, .large])
        .appSheetStyle()
    }

    private var customServiceSheet: some View {
        CustomValueSheet(
            title: Strings.Registration.customServiceTitle,
            placeholder: Strings.Registration.customServicePlaceholder
        ) { value in
            appState.registrationDraft.customServiceNames.append(value)
            serviceName = value
            activeSheet = nil
        }
    }

    private var customDurationSheet: some View {
        CustomValueSheet(
            title: Strings.Registration.customDurationTitle,
            placeholder: Strings.Registration.customDurationPlaceholder
        ) { value in
            appState.registrationDraft.customDurations.append(value)
            duration = value
            activeSheet = nil
        }
    }

    private func saveService() {
        guard let serviceName else { return }
        let formattedPrice = price.isEmpty ? "0 \(Strings.Registration.currency)" : "\(price) \(Strings.Registration.currency)"
        appState.registrationDraft.services.append(
            MockService(name: serviceName, duration: duration ?? "", price: formattedPrice)
        )
        dismiss()
    }
}

#Preview {
    AddServiceView().environmentObject(AppState())
}
