import SwiftUI

/// Profile, quick actions, stats, and visit history for one client.
/// Pushed onto `ClientsListView`'s `NavigationStack`. Resolve the latest
/// client by ID so a workspace refresh updates an already-open detail.
struct ClientDetailView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL
    @State private var contactAction: ContactAction?
    @State private var contactUnavailable = false
    @State private var confirmBlock = false
    @State private var blockFailed = false
    private let initialClient: Client
    private let allowBooking: Bool
    init(client: Client, allowBooking: Bool = true) { initialClient = client; self.allowBooking = allowBooking }
    private var client: Client { appState.clients.first { $0.id == initialClient.id } ?? initialClient }

    private enum ContactAction { case call, whatsApp }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                profileHeader(client)
                    .padding(.top, 14)

                actionChips
                    .padding(.top, 16)

                if !appState.usesBackend {
                    statsRow(client).padding(.top, 18)
                }

                if let upcoming = client.upcomingVisit {
                    upcomingCard(upcoming)
                        .padding(.top, 14)
                }

                if let note = client.note {
                    noteCard(note)
                        .padding(.top, 14)
                }

                if appState.usesBackend {
                    if client.blocked {
                        Text(L("clients.blocked")).font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    }
                    savedAppointments.padding(.top, 18)
                } else {
                    historySection(client).padding(.top, 18)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(client.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.light, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                if allowBooking { Button(Strings.Clients.book) { appState.openNewAppointment(client: client) } }
            }
        }
        .task { await appState.loadClientVisits(client.id) }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .alert(L(client.blocked ? "clients.unblockQuestion" : "clients.blockQuestion"), isPresented: $confirmBlock) {
            Button(L(client.blocked ? "clients.unblock" : "clients.block"), role: .destructive) {
                Task { blockFailed = !(await appState.setClientBlocked(client, blocked: !client.blocked)) }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: { Text(L(client.blocked ? "clients.unblockHint" : "clients.blockHint")) }
        .alert(L("backend.errorTitle"), isPresented: $blockFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
        .alert(client.phone, isPresented: Binding(
            get: { contactAction != nil }, set: { if !$0 { contactAction = nil } }
        )) {
            if let action = contactAction {
                Button(action == .call ? Strings.Clients.call : Strings.Clients.whatsApp) {
                    let digits = Client.phoneDigits(client.phone)
                    let address = action == .call ? "tel:+\(digits)" : "https://wa.me/\(digits)"
                    guard let url = URL(string: address) else { return }
                    openURL(url) { accepted in contactUnavailable = !accepted }
                }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        }
        .alert(Strings.Clients.contactUnavailableTitle, isPresented: $contactUnavailable) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: {
            Text(Strings.Clients.contactUnavailableMessage)
        }
    }

    private func profileHeader(_ client: Client) -> some View {
        VStack(spacing: 10) {
            Text(client.initials)
                .font(.system(size: 24, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 76, height: 76)
                .background(AppColor.brand)
                .clipShape(Circle())

            Text(client.name)
                .font(.system(size: 19, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text(client.phone)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(AppColor.textSecondary)

            if let group = client.segment, !client.blocked {
                let style = ClientGroupStyle.of(group)
                Text(group.chipTitle)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(style.text)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(style.fill)
                    .clipShape(Capsule())
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var actionChips: some View {
        HStack(spacing: 8) {
            actionChip(title: Strings.Clients.whatsApp, isPrimary: true) { contactAction = .whatsApp }
            actionChip(title: Strings.Clients.call, isPrimary: false) { contactAction = .call }
            if appState.usesBackend {
                Button { confirmBlock = true } label: {
                    Text(L(client.blocked ? "clients.unblockShort" : "clients.blockShort"))
                        .lineLimit(1).minimumScaleFactor(0.65)
                }
                    .buttonStyle(AppButtonStyle(variant: .destructiveFilled))
                    .disabled(appState.isBusy)
            }
        }
    }

    private func actionChip(title: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(AppButtonStyle(variant: isPrimary ? .brand : .secondary))
    }

    private func statsRow(_ client: Client) -> some View {
        Card(radius: Radius.cardLarge) {
            HStack(spacing: 0) {
                statColumn(value: "\(client.visitCount)", label: Strings.Clients.visits)
                Divider().frame(height: 32)
                statColumn(value: client.totalSpent, label: Strings.Clients.totalSpent)
                Divider().frame(height: 32)
                statColumn(value: client.averageCheck, label: Strings.Clients.averageCheck)
            }
        }
    }

    private func statColumn(value: String, label: String) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func upcomingCard(_ text: String) -> some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Strings.Clients.upcomingVisit.uppercased())
                    .font(.system(size: 10, weight: .bold))
                    .tracking(0.6)
                    .foregroundColor(AppColor.brand)
                Text(text)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.ink)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func noteCard(_ text: String) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 6) {
                EyebrowText(text: Strings.Clients.note)
                Text(text)
                    .font(.system(size: 13.5))
                    .foregroundColor(AppColor.ink)
            }
        }
    }

    private func historySection(_ client: Client) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Strings.Clients.visitHistory)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(AppColor.ink)
            VStack(spacing: 8) {
                ForEach(client.visitHistory) { visit in
                    Card(radius: Radius.cardSmall, padding: 12) {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(visit.service)
                                    .font(AppFont.rowTitle)
                                    .foregroundColor(AppColor.ink)
                                Text(visit.date)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            Text(visit.price)
                                .font(AppFont.rowTitle)
                                .foregroundColor(AppColor.ink)
                        }
                    }
                }
            }
        }
    }

    private var savedAppointments: some View {
        let appointments = appState.bookings.filter { $0.clientPhone == client.phone }.sorted { $0.start > $1.start }
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("backend.clientAppointments")).font(AppFont.cardTitle)
            if appointments.isEmpty {
                Text(L("backend.noAppointments")).font(AppFont.body).foregroundColor(AppColor.textSecondary)
            }
            ForEach(appointments) { appointment in
                Card(radius: Radius.cardSmall, padding: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(appointment.serviceNames).font(AppFont.rowTitle)
                        if let place = appointment.workplace { Text(place.label).font(.caption).foregroundColor(AppColor.textSecondary) }
                        Text(BookingCalendar.display(appointment.start, date: .abbreviated, time: .shortened))
                            .font(.caption).foregroundColor(AppColor.textSecondary)
                        if appState.cancelledAppointmentIDs.contains(appointment.id) {
                            Text(L("backend.cancelled")).font(.caption).foregroundColor(.red)
                        } else {
                            Text(BookingCalendar.money(appointment.price)).font(.caption)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

#Preview {
    ClientDetailView(client: ClientMocks.all[0]).environmentObject(AppState())
}
