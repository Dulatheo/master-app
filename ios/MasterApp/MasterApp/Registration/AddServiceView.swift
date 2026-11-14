import SwiftUI

/// Sheet presented from My Services for adding or editing one service.
/// Doesn't touch `AppRouter.screen` -- dismissing it (Cancel or Save) just
/// closes the sheet, leaving whichever Registration step was showing underneath.
struct AddServiceView: View {
    @EnvironmentObject private var profile: ProfileStore
    @Environment(\.dismiss) private var dismiss

    private let editing: MockService?
    @State private var serviceName: String?
    @State private var duration: String?
    @State private var color: String
    @State private var price: String
    @State private var activeSheet: ServiceSheet?

    private enum ServiceSheet: Identifiable {
        case picker
        case customDuration
        var id: Int { hashValue }
    }

    init(editing: MockService? = nil) {
        self.editing = editing
        _color = State(initialValue: editing?.resolvedColor ?? ServicePalette.defaultColor(for: UUID()))
        _serviceName = State(initialValue: editing?.name)
        _duration = State(initialValue: editing?.duration)
        _price = State(initialValue: Self.formatThousands(editing?.price.filter(\.isNumber) ?? ""))
    }

    var body: some View {
        NavigationStack {
            form
                .navigationTitle(editing == nil ? Strings.Registration.addServiceTitle : L("registration.editServiceTitle"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(Strings.Registration.cancel) { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    PrimaryButton(
                        title: editing == nil ? Strings.Registration.saveService : Strings.More.saveChanges,
                        style: canSave ? .dark : .disabled
                    ) {
                        saveService()
                    }
                    .padding(.horizontal, Spacing.lg)
                    .padding(.vertical, Spacing.base)
                    .background(.bar)
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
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

                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        EyebrowText(text: L("service.color"))
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 4), spacing: 12) {
                            ForEach(Array(ServicePalette.colors.enumerated()), id: \.element) { index, hex in
                                Button { color = hex } label: {
                                    Circle().fill(ServicePalette.display(hex))
                                        .frame(width: 44, height: 44)
                                        .overlay { if color == hex { Image(systemName: "checkmark").foregroundColor(.white).font(.headline) } }
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(L("service.color.\(index)"))
                                .accessibilityAddTraits(color == hex ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.top, 12)

                priceCard
                    .padding(.top, 12)

            }
            .padding(.horizontal, Spacing.lg)
            .padding(.bottom, Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .picker:
                ServiceCatalogPicker(selected: serviceName) { serviceName = $0 }
            case .customDuration:
                DurationPickerSheet { label in
                    addCustomDuration(label)
                    activeSheet = nil
                }
            }
        }
    }

    private var durationSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.Registration.duration)
            FlowLayout(spacing: 7) {
                ForEach(durationChoices, id: \.self) { option in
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

    private var durationChoices: [String] {
        let known = RegistrationMocks.durationOptions + profile.draft.customDurations
        guard let duration, !duration.isEmpty, !known.contains(duration) else { return known }
        return known + [duration]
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

    private func addCustomDuration(_ label: String) {
        let known = RegistrationMocks.durationOptions + profile.draft.customDurations
        if !known.contains(label) {
            profile.draft.customDurations.append(label)
        }
        duration = label
    }

    /// A service needs a name, a duration and a price above zero
    /// (`formatThousands` turns 0 into an empty string). Android's
    /// `ServiceEditor` applies the same rule.
    private var canSave: Bool {
        serviceName != nil && !(duration ?? "").isEmpty && !price.isEmpty
    }

    private func saveService() {
        guard canSave, let serviceName, let duration else { return }
        let service = MockService(id: editing?.id ?? UUID(), name: serviceName, duration: duration, price: "\(price) \(Strings.Registration.currency)", color: color)
        if let index = profile.draft.services.firstIndex(where: { $0.id == service.id }) {
            profile.draft.services[index] = service
        } else {
            profile.draft.services.append(service)
        }
        dismiss()
    }
}

/// Hours + minutes wheels for a custom service duration. Output matches
/// the preset chips (`30 min`, `1 h`, `1 h 30 min`).
private struct DurationPickerSheet: View {
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var hours = 1
    @State private var minutes = 0

    private let hourOptions = Array(0...12)
    private let minuteOptions = [0, 15, 30, 45]

    var body: some View {
        BottomSheetContainer(title: Strings.Registration.customDurationTitle) {
            VStack(spacing: Spacing.base) {
                HStack(spacing: 0) {
                    durationWheel(
                        label: Strings.Registration.hours,
                        selection: $hours,
                        values: hourOptions,
                        format: { "\($0)" }
                    )
                    durationWheel(
                        label: Strings.Registration.minutes,
                        selection: $minutes,
                        values: minuteOptions,
                        format: { String(format: "%02d", $0) }
                    )
                }

                PrimaryButton(
                    title: Strings.Registration.done,
                    style: isValid ? .brand : .disabled
                ) {
                    guard isValid else { return }
                    onSave(Self.format(hours: hours, minutes: minutes))
                    dismiss()
                }
            }
        }
        .preferredColorScheme(.light)
        .appSheetStyle(height: AppSheetHeight.durationPicker)
    }

    private var isValid: Bool { hours > 0 || minutes > 0 }

    private func durationWheel(label: String, selection: Binding<Int>, values: [Int], format: @escaping (Int) -> String) -> some View {
        VStack(spacing: Spacing.sm) {
            EyebrowText(text: label)
            Picker(label, selection: selection) {
                ForEach(values, id: \.self) { value in
                    Text(format(value)).tag(value)
                }
            }
            .pickerStyle(.wheel)
            .labelsHidden()
            .frame(maxWidth: .infinity)
            .frame(height: AppSheetHeight.timeWheel)
            .compositingGroup()
            .clipped()
        }
    }

    private static func format(hours: Int, minutes: Int) -> String {
        if hours == 0 {
            return "\(minutes) min"
        }
        if minutes == 0 {
            return "\(hours) h"
        }
        return "\(hours) h \(minutes) min"
    }
}

/// Catalog grouped into sections that open their own list, plus the
/// master's own services, which are stored on the server for this master only.
private struct ServiceCatalogPicker: View {
    @EnvironmentObject private var bookingSettings: BookingSettingsStore
    @EnvironmentObject private var session: AuthSession
    @Environment(\.dismiss) private var dismiss
    let selected: String?
    let onSelect: (String) -> Void
    @State private var query = ""
    @State private var customDraft: String?
    @State private var errorMessage: String?
    @State private var pendingDelete: BackendCustomService?

    private static let customID = "custom"

    var body: some View {
        NavigationStack {
            List {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        ForEach(RegistrationMocks.serviceCatalog) { section in
                            NavigationLink(value: section.id) { sectionLabel(section.title, count: section.items.count) }
                        }
                        NavigationLink(value: Self.customID) { sectionLabel(L("serviceCatalog.custom"), count: bookingSettings.customServices.count) }
                    }
                    Section { addCustomRow("") }
                } else {
                    let results = searchResults
                    Section {
                        ForEach(results, id: \.self) { optionRow($0) }
                        if results.isEmpty {
                            Text(L("location.noResults")).foregroundColor(AppColor.textSecondary)
                        }
                    }
                    Section { addCustomRow(query.trimmingCharacters(in: .whitespaces)) }
                }
            }
            .listStyle(.insetGrouped)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: L("serviceCatalog.searchPlaceholder"))
            .navigationTitle(Strings.Registration.serviceSheetTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(Strings.Registration.cancel) { dismiss() } }
            }
            .navigationDestination(for: String.self) { id in
                if id == Self.customID { customList } else if let section = RegistrationMocks.serviceCatalog.first(where: { $0.id == id }) { sectionList(section) }
            }
        }
        .tint(AppColor.brand)
        .disabled(session.isBusy)
        .sheet(isPresented: Binding(get: { customDraft != nil }, set: { if !$0 { customDraft = nil } })) {
            CustomValueSheet(title: Strings.Registration.customServiceTitle, placeholder: Strings.Registration.customServicePlaceholder,
                             initialValue: customDraft ?? "") { value in
                Task { await addCustom(value) }
            }
        }
        .alert(String(format: L("registration.deleteServiceQuestion"), pendingDelete?.name ?? ""),
                            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { service in
            Button(L("registration.deleteService"), role: .destructive) {
                Task { if !(await bookingSettings.deleteCustomService(service)) { errorMessage = session.lastError } }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        }
        .alert(L("backend.errorTitle"), isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .task { await bookingSettings.loadCustomServices() }
    }

    private var searchResults: [String] {
        let key = query.trimmingCharacters(in: .whitespaces).lowercased()
        let all = RegistrationMocks.serviceCatalog.flatMap(\.items) + bookingSettings.customServices.map(\.name)
        var seen = Set<String>()
        return all.filter { $0.lowercased().contains(key) && seen.insert($0.lowercased()).inserted }
    }

    private func sectionLabel(_ title: String, count: Int) -> some View {
        HStack {
            Text(title).foregroundColor(AppColor.ink)
            Spacer()
            Text("\(count)").foregroundColor(AppColor.textSecondary)
        }
    }

    private func sectionList(_ section: ServiceCatalogSection) -> some View {
        List {
            Section { ForEach(section.items, id: \.self) { optionRow($0) } }
            Section { addCustomRow("") }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(section.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var customList: some View {
        List {
            Section {
                ForEach(bookingSettings.customServices) { service in
                    optionRow(service.name)
                        .swipeActions {
                            Button(L("registration.deleteService"), role: .destructive) { pendingDelete = service }
                        }
                        .contextMenu {
                            Button(L("registration.deleteService"), role: .destructive) { pendingDelete = service }
                        }
                }
            } footer: {
                if bookingSettings.customServices.isEmpty { Text(L("serviceCatalog.customEmpty")) }
            }
            Section { addCustomRow("") }
        }
        .listStyle(.insetGrouped)
        .navigationTitle(L("serviceCatalog.custom"))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func optionRow(_ name: String) -> some View {
        Button { choose(name) } label: {
            HStack {
                Text(name).foregroundColor(AppColor.ink)
                Spacer()
                if name == selected { Image(systemName: "checkmark").foregroundColor(AppColor.brand) }
            }
        }
    }

    private func addCustomRow(_ initial: String) -> some View {
        Button { customDraft = initial } label: {
            Label(Strings.Registration.addCustomOption, systemImage: "plus").foregroundColor(AppColor.brand)
        }
    }

    private func addCustom(_ name: String) async {
        guard let created = await bookingSettings.addCustomService(named: name) else {
            customDraft = nil
            errorMessage = session.lastError ?? L("backend.requestFailed")
            return
        }
        customDraft = nil
        choose(created.name)
    }

    private func choose(_ name: String) {
        onSelect(name)
        dismiss()
    }
}

#Preview {
    AddServiceView().appEnvironment(AppDependencies())
}
