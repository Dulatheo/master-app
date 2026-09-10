import SwiftUI

/// Draft values are committed to the in-memory mock store only on Create.
struct NewAppointmentView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isEditing: Bool

    let initialClient: Client?
    let initialDate: Date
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
    @State private var search = ""
    @State private var showNewClient = false
    @State private var newClientName = ""
    @State private var newClientPhone = ""
    @State private var isCreating = false

    private enum SheetKind: Identifiable {
        case client, services, date
        var id: Self { self }
    }

    init(client: Client? = nil, date: Date = Date()) {
        initialClient = client
        initialDate = Calendar.current.startOfDay(for: date)
        _selectedClient = State(initialValue: client)
        _selectedDate = State(initialValue: Calendar.current.startOfDay(for: date))
    }

    private var totalMinutes: Int { services.reduce(0) { $0 + $1.minutes } }
    private var totalPrice: Int { services.reduce(0) { $0 + $1.price } }
    private var availableStarts: [Date] {
        appState.availableStarts(on: selectedDate, minutes: totalMinutes)
    }
    private var isDirty: Bool {
        selectedClient != initialClient || selectedDate != initialDate || !services.isEmpty
            || selectedStart != nil || !note.isEmpty || !remindClient || repeatEveryFourWeeks
            || !newClientName.isEmpty || !newClientPhone.isEmpty
    }
    private var occurrenceStarts: [Date] {
        guard let selectedStart else { return [] }
        return (0..<(repeatEveryFourWeeks ? occurrenceCount : 1)).compactMap {
            Calendar.current.date(byAdding: .weekOfYear, value: $0 * 4, to: selectedStart)
        }
    }
    private var conflictingOccurrence: Date? {
        occurrenceStarts.first { !appState.availableStarts(on: $0, minutes: totalMinutes).contains($0) }
    }
    private var validationMessage: String? {
        if selectedClient == nil { return "Choose a client" }
        if services.isEmpty { return "Choose at least one service" }
        if services.contains(where: { $0.price < 0 || $0.price > 10_000_000 || $0.minutes <= 0 }) {
            return "Check service price and duration"
        }
        if selectedStart == nil { return "Choose an available time" }
        if let conflict = conflictingOccurrence {
            return "Time unavailable on \(conflict.formatted(date: .abbreviated, time: .shortened)). Choose another time."
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    clientSection
                    servicesSection
                    dateSection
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
        .interactiveDismissDisabled(isDirty)
        .confirmationDialog("Discard this appointment?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .alert("Appointment", isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $activeSheet) { sheet in
            NavigationStack {
                Group {
                    switch sheet {
                    case .client: clientPicker
                    case .services: servicePicker
                    case .date:
                        DatePicker("Appointment date", selection: $selectedDate,
                                   in: Calendar.current.startOfDay(for: Date())..., displayedComponents: .date)
                            .datePickerStyle(.graphical).padding().navigationTitle("Choose date")
                    }
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbarBackground(AppColor.screenBackground, for: .navigationBar)
                .toolbarBackground(.visible, for: .navigationBar)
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
            EyebrowText(text: "Services")
            ForEach($services) { $service in
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name).font(AppFont.rowTitle).foregroundColor(AppColor.ink)
                                Text("\(service.minutes) min · \(BookingCalendar.money(service.price))")
                                    .font(.subheadline).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            Button {
                                services.removeAll { $0.id == service.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(AppColor.textMuted).frame(width: 32, height: 32)
                            }
                            .accessibilityLabel("Remove \(service.name)")
                        }
                        DisclosureGroup("Adjust price and duration") {
                            VStack(spacing: 14) {
                                Stepper("\(service.minutes) min", value: $service.minutes, in: 5...720, step: 5)
                                HStack {
                                    Text("Price, ₸")
                                    Spacer()
                                    TextField("Price", value: Binding(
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
                Label(services.isEmpty ? "Choose services" : "Add service", systemImage: "plus.circle.fill")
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
                    Text(selectedDate.formatted(.dateTime.weekday(.wide).day().month(.wide).year()))
                        .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.ink)
                    Spacer()
                    Image(systemName: "calendar")
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(dateStripDates, id: \.self) { date in
                        let isSelected = Calendar.current.isDate(date, inSameDayAs: selectedDate)
                        let isPast = date < Calendar.current.startOfDay(for: Date())
                        Button { selectedDate = date } label: {
                            VStack(spacing: 6) {
                                Text(date.formatted(.dateTime.weekday(.abbreviated))).font(.caption2)
                                Text(date.formatted(.dateTime.day())).font(.headline)
                            }
                            .frame(width: 48, height: 62)
                            .foregroundColor(isSelected ? .white : AppColor.ink)
                            .background(isSelected ? AppColor.brand : .white)
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                            .opacity(isPast ? 0.35 : 1)
                        }
                        .disabled(isPast)
                        .accessibilityLabel(date.formatted(date: .complete, time: .omitted))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        }
    }

    private var dateStripDates: [Date] {
        var calendar = Calendar.current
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
                    Text("\(totalMinutes) min").font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }
            if services.isEmpty {
                Text("Choose services to see available times.")
                    .font(.subheadline).foregroundColor(AppColor.textSecondary)
            } else if availableStarts.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("No available times on this day").font(.subheadline.weight(.semibold))
                        Button("Find next available day") { findNextDay() }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(0..<3, id: \.self) { period in timeGroup(period) }
            }
            if let selectedStart {
                Label(timeRange(selectedStart), systemImage: "clock")
                    .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.brand)
            }
        }
    }

    @ViewBuilder
    private func timeGroup(_ period: Int) -> some View {
        let slots = availableStarts.filter {
            let hour = Calendar.current.component(.hour, from: $0)
            return period == 0 ? hour < 12 : (period == 1 ? hour >= 12 && hour < 17 : hour >= 17)
        }
        if !slots.isEmpty {
            Text(["Morning", "Afternoon", "Evening"][period])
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
                    Text("Additional information for the master").font(.subheadline.weight(.semibold))
                    TextField("Client requests or procedure preferences (optional)", text: $note, axis: .vertical)
                        .focused($isEditing)
                        .lineLimit(3...6).font(.subheadline)
                }
            }
            Card {
                DisclosureGroup("More options") {
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle(Strings.NewAppointment.remindClient, isOn: $remindClient)
                        Text("Reminder preference only; messages are not sent in this preview.")
                            .font(.caption).foregroundColor(AppColor.textSecondary)
                        Toggle("Repeat every 4 weeks", isOn: $repeatEveryFourWeeks)
                        if repeatEveryFourWeeks {
                            Stepper("\(occurrenceCount) visits in total", value: $occurrenceCount, in: 2...12)
                            if let last = occurrenceStarts.last {
                                Text("Last visit: \(last.formatted(date: .abbreviated, time: .shortened))")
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
                        Text("Per visit · \(occurrenceCount) visits").font(.caption).foregroundColor(AppColor.textSecondary)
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
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return all }
        let digits = query.filter(\.isNumber)
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(query)
                || (!digits.isEmpty && $0.phone.filter(\.isNumber).contains(digits))
        }
    }

    private var clientPicker: some View {
        List {
            Section {
                DisclosureGroup("New client", isExpanded: $showNewClient) {
                    TextField("Name", text: $newClientName).textContentType(.name)
                    TextField("Phone number", text: $newClientPhone).keyboardType(.phonePad).textContentType(.telephoneNumber)
                    if let duplicate = duplicateClient {
                        Button("Use \(duplicate.name)") {
                            selectedClient = duplicate
                            activeSheet = nil
                        }
                    } else {
                        Button("Choose new client") { chooseNewClient() }
                            .disabled(newClientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || !(7...15).contains(newClientPhone.filter(\.isNumber).count))
                    }
                }
            }
            .listRowBackground(AppColor.cardBackground)
            Section(search.isEmpty && !appState.bookings.isEmpty ? "Recently booked first" : "Clients") {
                if orderedClients.isEmpty {
                    Text("No clients found. You can add a new client above.").foregroundColor(AppColor.textSecondary)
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
        .searchable(text: $search, prompt: "Name or phone number")
        .navigationTitle("Choose client")
    }

    private var duplicateClient: Client? {
        let digits = newClientPhone.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return appState.clients.first { $0.phone.filter(\.isNumber) == digits }
    }

    private var servicePicker: some View {
        List(appState.bookingServices) { service in
            let isSelected = services.contains { $0.id == service.id }
            Button {
                if isSelected {
                    services.removeAll { $0.id == service.id }
                } else {
                    services.append(BookingService(id: service.id, name: service.name,
                                                   minutes: max(5, BookingCalendar.durationMinutes(service.duration)),
                                                   price: Int(service.price.filter(\.isNumber)) ?? 0))
                }
            } label: {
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
        .background(AppColor.screenBackground)
        .navigationTitle("Choose services")
    }

    private func chooseNewClient() {
        let name = newClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        selectedClient = Client(name: name, phone: newClientPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                                initials: name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
                                segment: .new, visitCount: 0, lastVisit: "No visits yet", totalSpent: "0 ₸", averageCheck: "—",
                                upcomingVisit: nil, note: nil, visitHistory: [])
        activeSheet = nil
    }

    private func timeRange(_ start: Date) -> String {
        let end = start.addingTimeInterval(Double(totalMinutes * 60))
        return "\(BookingCalendar.time(start))–\(BookingCalendar.time(end))"
    }

    private func revalidateTime() {
        if let selectedStart, !availableStarts.contains(selectedStart) { self.selectedStart = nil }
    }

    private func findNextDay() {
        for offset in 1...60 {
            guard let day = Calendar.current.date(byAdding: .day, value: offset, to: selectedDate) else { continue }
            if !appState.availableStarts(on: day, minutes: totalMinutes).isEmpty {
                selectedDate = day
                return
            }
        }
        errorMessage = "No available time in the next 60 days. Try a shorter duration or review your working hours."
    }

    private func create() {
        guard !isCreating, validationMessage == nil, let selectedClient else { return }
        isCreating = true
        if appState.createBookings(client: selectedClient, services: services, starts: occurrenceStarts,
                                   note: note, remindClient: remindClient) {
            dismiss()
        } else {
            isCreating = false
            revalidateTime()
            errorMessage = "This time is no longer available. Please choose another time."
        }
    }
}

#Preview {
    NewAppointmentView().environmentObject(AppState())
}
