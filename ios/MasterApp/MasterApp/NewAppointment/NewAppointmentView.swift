import SwiftUI

/// Draft values are sent for saving only when Create is confirmed.
struct NewAppointmentView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isEditing: Bool

    let initialClient: Client?
    let initialDate: Date
    let initialStart: Date?
    @State private var selectedClient: Client?
    @State private var services: [BookingService] = []
    @State private var selectedDate: Date
    @State private var selectedStart: Date?
    @State private var note = ""
    @State private var remindClient = true
    @State private var repeatEveryFourWeeks = false
    @State private var occurrenceCount = 4
    @State private var activeSheet: SheetKind?
    @State private var confirmDiscard = false
    @State private var errorMessage: String?
    @State private var isAddingService = false
    @State private var servicesBeforeAdd: [MockService] = []
    @State private var search = ""
    @State private var showNewClient = false
    @State private var newClientName = ""
    @State private var newClientPhone = ""
    @State private var isCreating = false

    private enum SheetKind: Identifiable {
        case client, services, date
        var id: Self { self }
    }

    init(client: Client? = nil, date: Date = Date(), start: Date? = nil) {
        initialClient = client
        initialDate = BookingCalendar.calendar.startOfDay(for: start ?? date)
        initialStart = start
        _selectedClient = State(initialValue: client)
        _selectedDate = State(initialValue: BookingCalendar.calendar.startOfDay(for: start ?? date))
        _selectedStart = State(initialValue: start)
    }

    private var totalMinutes: Int { services.reduce(0) { $0 + $1.minutes } }
    private var totalPrice: Int { services.reduce(0) { $0 + $1.price } }
    private var availableStarts: [Date] {
        appState.availableStarts(on: selectedDate, minutes: totalMinutes)
    }
    private var isDirty: Bool {
        selectedClient != initialClient || selectedDate != initialDate || !services.isEmpty
            || selectedStart != initialStart || !note.isEmpty || !remindClient || repeatEveryFourWeeks
            || !newClientName.isEmpty || !newClientPhone.isEmpty
    }
    private var occurrenceStarts: [Date] {
        guard let selectedStart else { return [] }
        return (0..<(repeatEveryFourWeeks ? occurrenceCount : 1)).compactMap {
            BookingCalendar.calendar.date(byAdding: .weekOfYear, value: $0 * 4, to: selectedStart)
        }
    }
    private var conflictingOccurrence: Date? {
        occurrenceStarts.first { !appState.availableStarts(on: $0, minutes: totalMinutes).contains($0) }
    }
    private var validationMessage: String? {
        if selectedClient == nil { return Strings.NewAppointment.validationChooseClient }
        if services.isEmpty { return Strings.NewAppointment.validationChooseService }
        if services.contains(where: { $0.price < 0 || $0.price > 10_000_000 || $0.minutes <= 0 }) {
            return Strings.NewAppointment.validationCheckPriceAndDuration
        }
        if selectedStart == nil { return Strings.NewAppointment.validationChooseTime }
        if let conflict = conflictingOccurrence {
            return Strings.NewAppointment.validationTimeUnavailable(date: BookingCalendar.display(conflict, date: .abbreviated, time: .shortened))
        }
        return nil
    }

    private var appointmentAddress: String {
        let draft = appState.registrationDraft
        if let start = selectedStart { return draft.workplace(at: start, minutes: totalMinutes)?.label ?? L("places.noInterval") }
        let intervals = draft.intervals(on: selectedDate)
        let places = intervals.compactMap { interval in draft.workplaces?.first { $0.id == interval.workplaceId } }
        if Set(places.map(\.id)).count == 1 { return places.first!.label }
        if intervals.isEmpty { return draft.workIntervals == nil && !draft.address.isEmpty ? draft.address : L("places.noInterval") }
        return intervals.compactMap { interval -> String? in
            guard let place = draft.workplaces?.first(where: { $0.id == interval.workplaceId }) else { return nil }
            return String(format: "%02d:%02d–%02d:%02d · %@", interval.start / 60, interval.start % 60, interval.end / 60, interval.end % 60, place.label)
        }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    clientSection
                    servicesSection
                    dateSection
                    Text(appointmentAddress)
                        .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    timeSection
                    detailsSection
                }
                .padding(Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.screenBackground.ignoresSafeArea())
            .navigationTitle(Strings.NewAppointment.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Strings.NewAppointment.cancel) {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(Strings.NewAppointment.done) { isEditing = false }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { bookingFooter }
        }
        .tint(AppColor.brand)
        // Cards use the app's fixed light palette, so system controls must
        // use the same appearance even when the device is in dark mode.
        .preferredColorScheme(.light)
        .interactiveDismissDisabled(isDirty || isCreating)
        .disabled(isCreating)
        .alert(Strings.NewAppointment.discardTitle, isPresented: $confirmDiscard) {
            Button(Strings.NewAppointment.discardChanges, role: .destructive) { dismiss() }
            Button(Strings.NewAppointment.keepEditing, role: .cancel) {}
        }
        .alert(Strings.NewAppointment.errorAlertTitle, isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button(Strings.NewAppointment.ok, role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $activeSheet) { sheet in
            if sheet == .date {
                AppCalendarSheet(selectedDate: selectedDate, minimumDate: Date()) { date in
                    selectedDate = date
                }
            } else {
                NavigationStack {
                    Group {
                        if sheet == .client {
                            clientPicker
                        } else {
                            servicePicker
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarColorScheme(.light, for: .navigationBar)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(Strings.NewAppointment.done) { activeSheet = nil }
                        }
                    }
                }
                .tint(AppColor.brand)
                .preferredColorScheme(.light)
                .presentationDetents([.large])
            }
        }
        .onChange(of: selectedDate) { _ in selectedStart = nil }
        .onChange(of: services) { _ in revalidateTime() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { revalidateTime() }
        }
    }

    private var clientSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                FormDisclosureRow(label: Strings.NewAppointment.client,
                                  value: selectedClient?.name ?? Strings.NewAppointment.clientPlaceholder,
                                  isPlaceholder: selectedClient == nil) { activeSheet = .client }
                if let client = selectedClient {
                    Text(client.phone).font(.subheadline).foregroundColor(AppColor.textSecondary)
                    if let clientNote = client.note, !clientNote.isEmpty {
                        Label(clientNote, systemImage: "info.circle")
                            .font(.caption).foregroundColor(AppColor.textSecondary)
                    }
                }
            }
        }
    }

    private var servicesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            EyebrowText(text: Strings.NewAppointment.servicesSectionLabel)
            ForEach($services) { $service in
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name).font(AppFont.rowTitle).foregroundColor(AppColor.ink)
                                Text("\(Strings.Common.minutesShort(service.minutes)) · \(BookingCalendar.money(service.price))")
                                    .font(.subheadline).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            Button {
                                services.removeAll { $0.id == service.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(AppColor.textMuted).frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Strings.NewAppointment.removeService(name: service.name))
                        }
                        DisclosureGroup(Strings.NewAppointment.adjustPriceAndDuration) {
                            VStack(spacing: 14) {
                                Stepper(Strings.Common.minutesShort(service.minutes), value: $service.minutes, in: 5...720, step: 5)
                                HStack {
                                    Text(Strings.NewAppointment.priceFieldLabel)
                                    Spacer()
                                    TextField(Strings.NewAppointment.pricePlaceholder, value: Binding(
                                        get: { service.price },
                                        set: { service.price = min(10_000_000, max(0, $0)) }
                                    ), format: .number.grouping(.never))
                                        .keyboardType(.numberPad).multilineTextAlignment(.trailing)
                                        .focused($isEditing)
                                        .textFieldStyle(.roundedBorder).frame(width: 130)
                                }
                            }
                            .foregroundColor(AppColor.ink)
                            .padding(.top, 12)
                        }
                        .font(.subheadline)
                    }
                }
            }
            Button { activeSheet = .services } label: {
                Label(services.isEmpty ? Strings.NewAppointment.chooseServicesLabel : Strings.NewAppointment.addServiceLabel, systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            EyebrowText(text: Strings.NewAppointment.date)
            Button { activeSheet = .date } label: {
                HStack {
                    Text(selectedDate.formatted(BookingCalendar.formatStyle.weekday(.wide).day().month(.wide).year()))
                        .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.ink)
                    Spacer()
                    Image(systemName: "calendar")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(dateStripDates, id: \.self) { date in
                        let isSelected = BookingCalendar.calendar.isDate(date, inSameDayAs: selectedDate)
                        let isPast = date < BookingCalendar.calendar.startOfDay(for: Date())
                        Button { selectedDate = date } label: {
                            VStack(spacing: 6) {
                                Text(date.formatted(BookingCalendar.formatStyle.weekday(.abbreviated))).font(.caption2)
                                Text(date.formatted(BookingCalendar.formatStyle.day())).font(.headline)
                            }
                            .frame(width: 48, height: 62)
                            .foregroundColor(isSelected ? .white : AppColor.ink)
                            .background(isSelected ? AppColor.brand : .white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .opacity(isPast ? 0.35 : 1)
                        }
                        .disabled(isPast)
                        .accessibilityLabel(BookingCalendar.display(date, date: .complete, time: .omitted))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var dateStripDates: [Date] {
        var calendar = BookingCalendar.calendar
        calendar.firstWeekday = 2
        let start = calendar.dateInterval(of: .weekOfYear, for: selectedDate)?.start ?? selectedDate
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                EyebrowText(text: Strings.NewAppointment.time)
                Spacer()
                if totalMinutes > 0 {
                    Text(Strings.Common.minutesShort(totalMinutes)).font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }
            if services.isEmpty {
                Text(Strings.NewAppointment.chooseServicesHint)
                    .font(.subheadline).foregroundColor(AppColor.textSecondary)
            } else if availableStarts.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(Strings.NewAppointment.noAvailableTimesTitle).font(.subheadline.weight(.semibold))
                        Button(Strings.NewAppointment.findNextAvailableDay) { findNextDay() }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(0..<3, id: \.self) { period in timeGroup(period) }
            }
            if let selectedStart {
                Label(timeRange(selectedStart), systemImage: "clock")
                    .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.brand)
                if totalMinutes > 0 && !availableStarts.contains(selectedStart) {
                    Text(Strings.Schedule.timeUnavailableAlertTitle)
                        .font(.caption).foregroundColor(.red)
                }
            }
        }
    }

    @ViewBuilder
    private func timeGroup(_ period: Int) -> some View {
        let slots = availableStarts.filter {
            let hour = BookingCalendar.calendar.component(.hour, from: $0)
            return period == 0 ? hour < 12 : (period == 1 ? hour >= 12 && hour < 17 : hour >= 17)
        }
        if !slots.isEmpty {
            Text([Strings.NewAppointment.periodMorning, Strings.NewAppointment.periodAfternoon, Strings.NewAppointment.periodEvening][period])
                .font(.caption).foregroundColor(AppColor.textSecondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(slots, id: \.self) { start in
                    Button { selectedStart = start } label: {
                        Text(BookingCalendar.time(start)).font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity).padding(.vertical, 12)
                            .foregroundColor(selectedStart == start ? .white : AppColor.ink)
                            .background(selectedStart == start ? AppColor.brand : .white)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    .accessibilityLabel(timeRange(start))
                    .accessibilityAddTraits(selectedStart == start ? .isSelected : [])
                }
            }
        }
    }

    private var detailsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.NewAppointment.additionalInfoLabel).font(.subheadline.weight(.semibold))
                    TextField(Strings.NewAppointment.notePlaceholder, text: $note, axis: .vertical)
                        .focused($isEditing)
                        .lineLimit(3...6).font(.subheadline)
                }
            }
            Card {
                DisclosureGroup(Strings.NewAppointment.moreOptions) {
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle(Strings.NewAppointment.remindClient, isOn: $remindClient)
                        Text(Strings.NewAppointment.reminderPreviewNote)
                            .font(.caption).foregroundColor(AppColor.textSecondary)
                        Toggle(Strings.NewAppointment.repeatWeekly, isOn: $repeatEveryFourWeeks)
                        if repeatEveryFourWeeks {
                            Stepper(Strings.NewAppointment.visitsInTotal(occurrenceCount), value: $occurrenceCount, in: 2...12)
                            if let last = occurrenceStarts.last {
                                Text(Strings.NewAppointment.lastVisitLabel(BookingCalendar.display(last, date: .abbreviated, time: .shortened)))
                                    .font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                        }
                    }.font(.subheadline).padding(.top, 14)
                }
            }
        }
    }

    private var bookingFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedStart.map(timeRange) ?? "\(totalMinutes) min")
                        .font(.subheadline.weight(.semibold))
                    if repeatEveryFourWeeks {
                        Text(Strings.NewAppointment.perVisitCount(occurrenceCount)).font(.caption).foregroundColor(AppColor.textSecondary)
                    }
                }
                Spacer()
                Text(BookingCalendar.money(totalPrice)).font(.title3.weight(.bold))
            }
            if let message = validationMessage {
                Text(message).font(.caption).foregroundColor(AppColor.textSecondary)
            }
            PrimaryButton(title: Strings.NewAppointment.create,
                          style: validationMessage == nil && !isCreating ? .dark : .disabled) { create() }
        }
        .padding(.horizontal, Spacing.lg).padding(.vertical, 12)
        .foregroundColor(AppColor.ink)
        .background(Color.white)
    }

    private var orderedClients: [Client] {
        let phones = appState.bookings.reversed().map(\.clientPhone)
        let all = appState.clients.sorted {
            (phones.firstIndex(of: $0.phone) ?? Int.max) < (phones.firstIndex(of: $1.phone) ?? Int.max)
        }
        return all.filter { $0.matches(search: search) }
    }

    private var clientPicker: some View {
        List {
            Section {
                DisclosureGroup(Strings.NewAppointment.newClientDisclosure, isExpanded: $showNewClient) {
                    HStack {
                        TextField(Strings.NewAppointment.newClientPhonePlaceholder, text: $newClientPhone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                            .onChange(of: newClientPhone) { value in
                                let formatted = ContactPhoneFormat.format(value)
                                if newClientPhone != formatted { newClientPhone = formatted }
                            }
                        ContactImportButton { name, phone in
                            newClientName = name
                            newClientPhone = ContactPhoneFormat.format(phone)
                        }
                    }
                    TextField(Strings.NewAppointment.newClientNamePlaceholder, text: $newClientName).textContentType(.name)
                    if let duplicate = duplicateClient {
                        Button(Strings.NewAppointment.useDuplicateClient(name: duplicate.name)) {
                            selectedClient = duplicate
                            activeSheet = nil
                        }
                    } else {
                        Button(Strings.NewAppointment.chooseNewClientButton) { chooseNewClient() }
                            .disabled(newClientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || !(7...15).contains(newClientPhone.filter(\.isNumber).count))
                    }
                }
            }
            .listRowBackground(AppColor.cardBackground)
            Section(search.isEmpty && !appState.bookings.isEmpty ? Strings.NewAppointment.recentlyBookedSection : Strings.Clients.title) {
                if orderedClients.isEmpty {
                    Text(Strings.NewAppointment.noClientsFoundHint).foregroundColor(AppColor.textSecondary)
                }
                ForEach(orderedClients) { client in
                    Button {
                        selectedClient = client
                        activeSheet = nil
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(client.name).foregroundColor(AppColor.ink)
                                Text(client.phone).font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            if selectedClient?.id == client.id { Image(systemName: "checkmark") }
                        }
                    }
                }
            }
            .listRowBackground(AppColor.cardBackground)
        }
        .scrollContentBackground(.hidden)
        .background(AppColor.screenBackground)
        .searchable(text: $search, prompt: Strings.NewAppointment.searchPrompt)
        .navigationTitle(Strings.NewAppointment.chooseClientTitle)
    }

    private var duplicateClient: Client? {
        let digits = newClientPhone.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        if appState.usesBackend {
            return appState.clients.first { BackendContact.normalizedPhone($0.phone) == BackendContact.normalizedPhone(newClientPhone) }
        }
        return appState.clients.first { $0.phone.filter(\.isNumber) == digits }
    }

    private var servicePicker: some View {
        Group {
            if appState.bookingServices.isEmpty {
                // Same empty state as "My services" in More.
                ScrollView {
                    VStack(spacing: 5) {
                        Text(Strings.Registration.noServicesTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppColor.textSecondary)
                        Text(Strings.Registration.noServicesSubtitle)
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
                    .padding(Spacing.lg)
                }
            } else {
                List(appState.bookingServices) { service in
                    let isSelected = services.contains { $0.id == service.id }
                    Button { toggle(service) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name).foregroundColor(AppColor.ink)
                                Text("\(service.duration) · \(service.price)").font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        }.padding(.vertical, 6)
                    }
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .listRowBackground(AppColor.cardBackground)
                }
                .scrollContentBackground(.hidden)
            }
        }
        .background(AppColor.screenBackground)
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: Strings.Registration.addService, style: appState.isBusy ? .disabled : .brand) {
                servicesBeforeAdd = appState.registrationDraft.services
                isAddingService = true
            }
            .padding(Spacing.lg)
            .background(.bar)
        }
        // Same editor as "My services" in More; the new service is saved and selected.
        .sheet(isPresented: $isAddingService, onDismiss: saveAddedService) {
            AddServiceView().environmentObject(appState).appSheetStyle(showDragIndicator: false)
        }
        .navigationTitle(Strings.NewAppointment.chooseServicesTitle)
    }

    private func toggle(_ service: MockService) {
        if services.contains(where: { $0.id == service.id }) {
            services.removeAll { $0.id == service.id }
        } else {
            services.append(BookingService(id: service.id, name: service.name,
                                           minutes: max(5, BookingCalendar.durationMinutes(service.duration)),
                                           price: Int(service.price.filter(\.isNumber)) ?? 0, color: service.resolvedColor))
        }
    }

    /// `AddServiceView` appends to the profile draft; persist it like More does.
    private func saveAddedService() {
        let before = servicesBeforeAdd
        guard let added = appState.registrationDraft.services.first(where: { new in !before.contains { $0.id == new.id } }) else { return }
        Task {
            if await appState.saveProfile(appState.registrationDraft) {
                SuccessBanner.show(L("banner.serviceAdded"))
                if let saved = appState.bookingServices.first(where: { $0.id == added.id }), !services.contains(where: { $0.id == saved.id }) {
                    toggle(saved)
                }
            } else {
                appState.registrationDraft.services = before
                errorMessage = appState.lastError ?? L("backend.requestFailed")
            }
        }
    }

    private func chooseNewClient() {
        let name = newClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedClient = Client(name: name, phone: newClientPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                                initials: name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
                                segment: .new, visitCount: 0, lastVisit: Strings.AddClient.noVisits, totalSpent: "0 ₸", averageCheck: "—",
                                upcomingVisit: nil, note: nil, visitHistory: [])
        activeSheet = nil
    }

    private func timeRange(_ start: Date) -> String {
        guard totalMinutes > 0 else { return BookingCalendar.time(start) }
        let end = start.addingTimeInterval(Double(totalMinutes * 60))
        return "\(BookingCalendar.time(start))–\(BookingCalendar.time(end))"
    }

    private func revalidateTime() {
        // A timeline selection is intentional. Preserve it and show validation
        // if the chosen services no longer fit, rather than replacing the time.
        if selectedStart == initialStart { return }
        if let selectedStart, !availableStarts.contains(selectedStart) { self.selectedStart = nil }
    }

    private func findNextDay() {
        for offset in 1...60 {
            guard let day = BookingCalendar.calendar.date(byAdding: .day, value: offset, to: selectedDate) else { continue }
            if !appState.availableStarts(on: day, minutes: totalMinutes).isEmpty {
                selectedDate = day
                return
            }
        }
        errorMessage = Strings.NewAppointment.findNextAvailableDayNoResult
    }

    private func create() {
        guard !isCreating, validationMessage == nil, let selectedClient else { return }
        isCreating = true
        Task {
            if await appState.saveBookings(client: selectedClient, services: services, starts: occurrenceStarts,
                                           note: note, remindClient: remindClient) {
                dismiss()
            } else {
                revalidateTime()
                errorMessage = appState.lastError ?? Strings.NewAppointment.timeUnavailableMessage
            }
            isCreating = false
        }
    }
}

#Preview {
    NewAppointmentView().environmentObject(AppState())
}
