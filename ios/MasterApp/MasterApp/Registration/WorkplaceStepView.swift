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

struct WorkplaceStepView: View {
    @EnvironmentObject private var appState: AppState
    @State private var editing: Workplace?
    @State private var removing: Workplace?
    private var places: [Workplace] { appState.registrationDraft.workplaces ?? [] }
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if places.isEmpty { Text(L("places.empty")).foregroundColor(AppColor.textSecondary).padding(30) }
                ForEach(places) { place in
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(place.label).font(AppFont.rowTitle)
                            if place.id == appState.registrationDraft.defaultWorkplaceId { Text(L("places.default")).foregroundColor(AppColor.brand) }
                            HStack {
                                Button(L("registration.editService")) { editing = place }
                                Spacer()
                                Menu {
                                    if place.id != appState.registrationDraft.defaultWorkplaceId {
                                        Button(L("places.makeDefault")) { appState.registrationDraft.defaultWorkplaceId = place.id }
                                    }
                                    if places.count > 1 {
                                        Button(L("places.delete"), role: .destructive) {
                                            if places.count == 2, let target = places.first(where: { $0.id != place.id }) { remove(place, replacing: target) }
                                            else { removing = place }
                                        }
                                    }
                                } label: { Image(systemName: "ellipsis") }
                            }
                        }
                    }
                }
            }.padding(Spacing.lg)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: L("places.add"), style: places.count < 30 ? .brand : .disabled) { editing = Workplace() }
                .padding(Spacing.lg).background(.bar)
        }
        .sheet(item: $editing) { place in
            WorkplaceForm(place: place, original: appState.registrationDraft) { updated in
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
            }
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
    @State private var name: String
    let place: Workplace
    let onSave: (Workplace) -> Void
    init(place: Workplace, original: RegistrationDraft, onSave: @escaping (Workplace) -> Void) {
        self.place=place; self.onSave=onSave
        let state=AppState(); state.registrationDraft=place.fields(original)
        _editor=StateObject(wrappedValue: state); _name=State(initialValue: place.name)
    }
    var body: some View {
        NavigationStack {
            VStack {
                TextField(L("places.name"), text: $name).padding(Spacing.lg)
                AddressFieldsStepView().environmentObject(editor)
            }.navigationTitle(L("places.add"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: Strings.More.saveChanges, style: editor.registrationDraft.city.isEmpty || editor.registrationDraft.address.isEmpty ? .disabled : .brand) {
                    let d=editor.registrationDraft
                    onSave(Workplace(id: place.id, name: name, city: d.city, region: d.region, address: d.address, apartment: d.apartment, floor: d.floor, entrance: d.entrance, additionalInfo: d.additionalInfo))
                    dismiss()
                }.padding(Spacing.lg)
            }
        }
    }
}
