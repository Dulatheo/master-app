import SwiftUI

/// Registration step 3 content: workplace address.
struct AddressFieldsStepView: View {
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
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(AppColor.textMuted)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $appState.registrationDraft.additionalInfo)
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundColor(AppColor.ink)
                        .scrollContentBackground(.hidden)
                        // Cancel the text container's inset so text aligns with the eyebrow and placeholder.
                        .padding(.horizontal, -5)
                        .frame(height: 72)
                }
            }
        }
    }
}

#Preview {
    WorkplaceStepView().environmentObject(AppState())
}

struct WorkplaceStepView: View {
    var showAddButton = true
    var addRequest = 0
    @EnvironmentObject private var appState: AppState
    @State private var editing: Workplace?
    @State private var removing: Workplace?
    private var places: [Workplace] { appState.registrationDraft.workplaces ?? [] }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text(Strings.Registration.workplaceSubtitle)
                    .font(AppFont.body)
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 8)
                if places.isEmpty { emptyState }
                ForEach(places) { place in
                    Card {
                        workplaceItemView(place: place)
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { editing = place }
                }
                if showAddButton {
                    SecondaryButton(title: L("places.add")) { editing = Workplace() }
                        .disabled(places.count >= 30)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: addRequest) { _ in editing = Workplace() }
        .sheet(item: $editing) { place in
            WorkplaceForm(place: place, original: appState.registrationDraft, isAdding: !places.contains { $0.id == place.id }) { updated in
                if let index = appState.registrationDraft.workplaces?.firstIndex(where: { $0.id == updated.id }) {
                    appState.registrationDraft.workplaces?[index] = updated
                } else { appState.registrationDraft.workplaces = places + [updated] }
                if appState.registrationDraft.defaultWorkplaceId == nil { appState.registrationDraft.defaultWorkplaceId = updated.id }
                if appState.registrationDraft.workIntervals == nil {
                    appState.registrationDraft.workIntervals = appState.registrationDraft.selectedWeekdays.sorted().flatMap {
                        let hours = appState.registrationDraft.hours(on: $0)
                        let day = $0
                        let start = BookingCalendar.minuteOfDay(hours.start), end = BookingCalendar.minuteOfDay(hours.end)
                        let pauseStart = BookingCalendar.minuteOfDay(appState.registrationDraft.breakStart)
                        let pauseEnd = BookingCalendar.minuteOfDay(appState.registrationDraft.breakEnd)
                        let spans = pauseEnd > pauseStart ? [(start, min(end, pauseStart)), (max(start, pauseEnd), end)] : [(start, end)]
                        return spans.filter { $0.1 > $0.0 }.map { WorkInterval(weekday: day, start: $0.0, end: $0.1, workplaceId: updated.id) }
                    }
                }
            }.appSheetStyle(showDragIndicator: false)
        }
        .sheet(item: $removing) { place in
            NavigationStack {
                List(places.filter { $0.id != place.id }) { target in
                    Button(target.label) { remove(place, replacing: target); removing = nil }
                }.navigationTitle(L("places.replacement"))
                    .toolbar { Button(Strings.Registration.cancel) { removing = nil } }
            }
        }
    }

    private func workplaceItemView(place: Workplace) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(place.label)
                    .font(AppFont.rowTitle)
                    .foregroundColor(AppColor.ink)
                if place.id == appState.registrationDraft.defaultWorkplaceId {
                    Text(L("places.default"))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(AppColor.brand)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(AppColor.brandTint, in: Capsule())
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Menu {
                Button { editing = place } label: {
                    Label(L("registration.editService"), systemImage: "pencil")
                }
                if place.id != appState.registrationDraft.defaultWorkplaceId {
                    Button(L("places.makeDefault")) { appState.registrationDraft.defaultWorkplaceId = place.id }
                }
                if places.count > 1 {
                    Button(L("places.delete"), role: .destructive) {
                        if places.count == 2, let target = places.first(where: { $0.id != place.id }) { remove(place, replacing: target) }
                        else { removing = place }
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(L("registration.editService"))
        }
    }

    private var emptyState: some View {
        VStack(spacing: 5) {
            Text(L("places.empty"))
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(AppColor.textSecondary)
            Text(L("places.emptyHint"))
                .font(.system(size: 12.5))
                .foregroundColor(AppColor.textMuted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 26)
        .padding(.horizontal, 20)
        .overlay(
            RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous)
                .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                .foregroundColor(AppColor.dashedBorder)
        )
    }
    private func remove(_ place: Workplace, replacing target: Workplace) {
        appState.registrationDraft.workplaces = places.filter { $0.id != place.id }
        if appState.registrationDraft.defaultWorkplaceId == place.id { appState.registrationDraft.defaultWorkplaceId = target.id }
        appState.registrationDraft.workIntervals = appState.registrationDraft.workIntervals?.map {
            var interval = $0
            if interval.workplaceId == place.id { interval.workplaceId = target.id }
            return interval
        }
    }
}
private struct WorkplaceForm: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var editor: AppState
    let isAdding: Bool
    let place: Workplace
    let onSave: (Workplace) -> Void
    init(place: Workplace, original: RegistrationDraft, isAdding: Bool, onSave: @escaping (Workplace) -> Void) {
        self.place=place; self.onSave=onSave; self.isAdding=isAdding
        let state=AppState(); state.registrationDraft=place.fields(original)
        _editor=StateObject(wrappedValue: state)
    }
    var body: some View {
        NavigationStack {
            AddressFieldsStepView()
                .environmentObject(editor)
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: isAdding ? L("registration.add") : Strings.More.saveChanges, style: editor.registrationDraft.city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || editor.registrationDraft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .disabled : .brand) {
                    let d=editor.registrationDraft
                    onSave(Workplace(id: place.id, name: place.name, city: d.city, region: d.region, address: d.address, apartment: d.apartment, floor: d.floor, entrance: d.entrance, additionalInfo: d.additionalInfo))
                    dismiss()
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, Spacing.base)
                .background(.bar)
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }
}
