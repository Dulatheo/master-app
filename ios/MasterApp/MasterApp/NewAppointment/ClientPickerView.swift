import SwiftUI

/// "Choose a client" list: existing clients (recently booked first) with
/// search, plus an inline form for a new client. Shared by New Appointment and
/// the timeline's quick-create sheet. Calls `onPick` with the chosen client.
struct ClientPickerView: View {
    // TODO(arch): "recently booked" ordering reads AppState bookings until BookingsStore (module 6).
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var clients: ClientsStore
    var selectedID: UUID?
    let onPick: (Client) -> Void

    @State private var search = ""
    @State private var showNewClient = false
    @State private var newClientName = ""
    @State private var newClientPhone = ""

    private var orderedClients: [Client] {
        let phones = appState.bookings.reversed().map(\.clientPhone)
        let all = clients.clients.sorted {
            (phones.firstIndex(of: $0.phone) ?? Int.max) < (phones.firstIndex(of: $1.phone) ?? Int.max)
        }
        return all.filter { $0.matches(search: search) }
    }

    var body: some View {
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
                        Button(Strings.NewAppointment.useDuplicateClient(name: duplicate.name)) { onPick(duplicate) }
                    } else {
                        Button(Strings.NewAppointment.chooseNewClientButton) { chooseNewClient() }
                            .disabled(newClientName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                      || !(7...15).contains(newClientPhone.filter(\.isNumber).count))
                    }
                }
            }
            .listRowBackground(AppColor.cardBackground)
            Section(search.isEmpty && !appState.bookings.isEmpty ? Strings.NewAppointment.recentlyBookedSection : Strings.Clients.title) {
                if clients.isLoading {
                    ProgressView().frame(maxWidth: .infinity)
                } else if orderedClients.isEmpty {
                    Text(Strings.NewAppointment.noClientsFoundHint).foregroundColor(AppColor.textSecondary)
                }
                ForEach(orderedClients) { client in
                    Button { onPick(client) } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(client.name).foregroundColor(AppColor.ink)
                                Text(client.phone).font(.caption).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            if selectedID == client.id { Image(systemName: "checkmark") }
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
        .task { await clients.load() }
    }

    private var duplicateClient: Client? {
        let digits = newClientPhone.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        if clients.isRemote {
            return clients.clients.first { BackendContact.normalizedPhone($0.phone) == BackendContact.normalizedPhone(newClientPhone) }
        }
        return clients.clients.first { $0.phone.filter(\.isNumber) == digits }
    }

    private func chooseNewClient() {
        let name = newClientName.trimmingCharacters(in: .whitespacesAndNewlines)
        onPick(Client(name: name, phone: newClientPhone.trimmingCharacters(in: .whitespacesAndNewlines),
                      initials: name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
                      segment: nil, visitCount: 0, lastVisit: Strings.AddClient.noVisits, totalSpent: "0 ₸", averageCheck: "—",
                      upcomingVisit: nil, note: nil, visitHistory: []))
    }
}
