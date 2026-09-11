import SwiftUI

/// Profile, quick actions, stats, and visit history for one client.
/// Pushed onto `ClientsListView`'s `NavigationStack` with the client
/// passed straight in, rather than looked up from an `AppState` id --
/// this is a stack push now, not a separate `Screen`, so it needs no
/// shared lookup key.
struct ClientDetailView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL
    @State private var contactAction: ContactAction?
    @State private var contactUnavailable = false
    let client: Client

    private enum ContactAction { case call, whatsApp }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                profileHeader(client)
                    .padding(.top, 14)

                actionChips
                    .padding(.top, 16)

                statsRow(client)
                    .padding(.top, 18)

                if let upcoming = client.upcomingVisit {
                    upcomingCard(upcoming)
                        .padding(.top, 14)
                }

                if let note = client.note {
                    noteCard(note)
                        .padding(.top, 14)
                }

                historySection(client)
                    .padding(.top, 18)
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
                Button(Strings.Clients.book) { appState.openNewAppointment(client: client) }
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .confirmationDialog(client.phone, isPresented: Binding(
            get: { contactAction != nil }, set: { if !$0 { contactAction = nil } }
        ), titleVisibility: .visible) {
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
        .alert("Unable to open this action", isPresented: $contactUnavailable) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: {
            Text("Calling may be unavailable on this device. You can use the phone number shown on the profile.")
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

            Text(client.segment.chipTitle)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(AppColor.brandTintText)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AppColor.brandTint)
                .clipShape(Capsule())
        }
        .frame(maxWidth: .infinity)
    }

    private var actionChips: some View {
        HStack(spacing: 8) {
            actionChip(title: Strings.Clients.book, isPrimary: true) {
                appState.openNewAppointment(client: client)
            }
            actionChip(title: Strings.Clients.call, isPrimary: false) { contactAction = .call }
            actionChip(title: Strings.Clients.whatsApp, isPrimary: false) { contactAction = .whatsApp }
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
}

#Preview {
    ClientDetailView(client: ClientMocks.all[0]).environmentObject(AppState())
}
