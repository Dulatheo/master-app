import SwiftUI

/// Registration step 3 content: workplace address.
struct WorkplaceStepView: View {
    @EnvironmentObject private var appState: AppState
    @StateObject private var detector = LocationDetector()
    @State private var showLocationPicker = false
    @State private var detected = false

    private var locationValue: String {
        KZLocations.display(city: appState.registrationDraft.city, region: appState.registrationDraft.region)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(Strings.Registration.workplaceSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                    .padding(.bottom, 14)

                Card {
                    VStack(spacing: 0) {
                        FormDisclosureRow(label: Strings.Registration.city,
                                          value: locationValue.isEmpty ? (detector.status == .locating ? L("location.detecting") : L("location.placeholder")) : locationValue,
                                          isPlaceholder: locationValue.isEmpty) {
                            showLocationPicker = true
                        }
                        if detected {
                            Text(L("location.detectedHint"))
                                .font(.caption).foregroundColor(AppColor.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.bottom, 10)
                        }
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
        .scrollDismissesKeyboard(.interactively)
        .sheet(isPresented: $showLocationPicker) {
            LocationPickerView(initialRegion: appState.registrationDraft.city.isEmpty ? KZLocations.region(named: appState.registrationDraft.region) : nil) { place in
                appState.registrationDraft.city = place.storedName
                appState.registrationDraft.region = place.storedRegion
                detected = false
            }
        }
        .onAppear(perform: detectLocation)
    }

    /// Suggests the current settlement once, only while nothing is chosen.
    private func detectLocation() {
        let draft = appState.registrationDraft
        guard draft.city.isEmpty && draft.region.isEmpty, detector.hasPermission || detector.canAsk else { return }
        detector.detect { result in
            guard appState.registrationDraft.city.isEmpty && appState.registrationDraft.region.isEmpty else { return }
            switch result {
            case .place(let place):
                appState.registrationDraft.city = place.storedName
                appState.registrationDraft.region = place.storedRegion
            case .region(let region):
                appState.registrationDraft.region = region.names[0]
            }
            detected = true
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
