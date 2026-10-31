import SwiftUI

/// Registration step 3 content: workplace address.
struct AddressFieldsStepView: View {
    @EnvironmentObject private var profile: ProfileStore
    @StateObject private var detector = LocationDetector()
    @State private var showLocationPicker = false
    @State private var detected = false

    private var locationValue: String {
        KZLocations.display(city: profile.draft.city, region: profile.draft.region)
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
                        FormFieldRow(label: Strings.Registration.address, text: $profile.draft.address, placeholder: Strings.Registration.addressPlaceholder)
                        CardRowDivider()
                        FormFieldRow(label: Strings.Registration.apartment, text: $profile.draft.apartment, placeholder: Strings.Registration.apartmentPlaceholder)
                        CardRowDivider()
                        HStack(spacing: 14) {
                            FormFieldRow(label: Strings.Registration.floor, text: $profile.draft.floor, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
                            FormFieldRow(label: Strings.Registration.entrance, text: $profile.draft.entrance, placeholder: Strings.Registration.dashPlaceholder, keyboardType: .numberPad)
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
            LocationPickerView(initialRegion: profile.draft.city.isEmpty ? KZLocations.region(named: profile.draft.region) : nil) { place in
                profile.draft.city = place.storedName
                profile.draft.region = place.storedRegion
                detected = false
            }
        }
        .onAppear(perform: detectLocation)
    }

    /// Suggests the current settlement once, only while nothing is chosen.
    private func detectLocation() {
        let draft = profile.draft
        guard draft.city.isEmpty && draft.region.isEmpty, detector.hasPermission || detector.canAsk else { return }
        detector.detect { result in
            guard profile.draft.city.isEmpty && profile.draft.region.isEmpty else { return }
            switch result {
            case .place(let place):
                profile.draft.city = place.storedName
                profile.draft.region = place.storedRegion
            case .region(let region):
                profile.draft.region = region.names[0]
            }
            detected = true
        }
    }

    private var notesCard: some View {
        Card {
            VStack(alignment: .leading, spacing: 7) {
                EyebrowText(text: Strings.Registration.additionalInfo)
                ZStack(alignment: .topLeading) {
                    if profile.draft.additionalInfo.isEmpty {
                        Text(Strings.Registration.additionalInfoPlaceholder)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(AppColor.textMuted)
                            .padding(.top, 8)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $profile.draft.additionalInfo)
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
    WorkplaceStepView().appEnvironment(AppDependencies())
}

struct WorkplaceStepView: View {
    var showAddButton = true
    var addRequest = 0
    @EnvironmentObject private var profile: ProfileStore
    @State private var editing: Workplace?
    @State private var removing: Workplace?
    private var places: [Workplace] { profile.draft.workplaces ?? [] }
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
            WorkplaceForm(place: place, original: profile.draft, isAdding: !places.contains { $0.id == place.id }) { updated in
                if let index = profile.draft.workplaces?.firstIndex(where: { $0.id == updated.id }) {
                    profile.draft.workplaces?[index] = updated
                } else { profile.draft.workplaces = places + [updated] }
                if profile.draft.defaultWorkplaceId == nil { profile.draft.defaultWorkplaceId = updated.id }
                if profile.draft.workIntervals == nil {
                    profile.draft.workIntervals = profile.draft.selectedWeekdays.sorted().flatMap {
                        let hours = profile.draft.hours(on: $0)
                        let day = $0
                        let start = BookingCalendar.minuteOfDay(hours.start), end = BookingCalendar.minuteOfDay(hours.end)
                        let pauseStart = BookingCalendar.minuteOfDay(profile.draft.breakStart)
                        let pauseEnd = BookingCalendar.minuteOfDay(profile.draft.breakEnd)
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
                if place.id == profile.draft.defaultWorkplaceId {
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
                if place.id != profile.draft.defaultWorkplaceId {
                    Button(L("places.makeDefault")) { profile.draft.defaultWorkplaceId = place.id }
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
        profile.draft.workplaces = places.filter { $0.id != place.id }
        if profile.draft.defaultWorkplaceId == place.id { profile.draft.defaultWorkplaceId = target.id }
        profile.draft.workIntervals = profile.draft.workIntervals?.map {
            var interval = $0
            if interval.workplaceId == place.id { interval.workplaceId = target.id }
            return interval
        }
    }
}
/// Owns the form's isolated (mock) copy of the profile; the content below observes its store.
private struct WorkplaceForm: View {
    @StateObject private var scope: AppDependencies
    let isAdding: Bool
    let place: Workplace
    let onSave: (Workplace) -> Void
    init(place: Workplace, original: RegistrationDraft, isAdding: Bool, onSave: @escaping (Workplace) -> Void) {
        self.place=place; self.onSave=onSave; self.isAdding=isAdding
        _scope = StateObject(wrappedValue: {
            let scope = AppDependencies()
            scope.profile.draft = place.fields(original)
            return scope
        }())
    }
    var body: some View {
        WorkplaceFormContent(profile: scope.profile, place: place, isAdding: isAdding, onSave: onSave)
    }
}

/// Observes the edited profile, so the Save button follows the city and address as they are typed.
private struct WorkplaceFormContent: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var profile: ProfileStore
    let place: Workplace
    let isAdding: Bool
    let onSave: (Workplace) -> Void
    var body: some View {
        NavigationStack {
            AddressFieldsStepView()
                .environmentObject(profile)
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                PrimaryButton(title: isAdding ? L("registration.add") : Strings.More.saveChanges, style: profile.draft.city.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || profile.draft.address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .disabled : .brand) {
                    let d=profile.draft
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
