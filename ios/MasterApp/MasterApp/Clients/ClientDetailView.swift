import SwiftUI

/// Profile, quick actions, stats, and visit history for one client.
/// Looks the client up from `AppState.selectedClientID` rather than
/// carrying it as an init parameter, matching how every other screen
/// reads its state off `AppState` here.
struct ClientDetailView: View {
    @EnvironmentObject private var appState: AppState

    private var client: Client? {
        ClientMocks.all.first { $0.id == appState.selectedClientID }
    }

    var body: some View {
        ScrollView {
            if let client {
                VStack(alignment: .leading, spacing: 0) {
                    topBar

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
        }
    }

    private var topBar: some View {
        HStack {
            Button(Strings.Clients.backToClients) {
                appState.go(to: .clients)
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(AppColor.textSecondary)
            Spacer()
            Text(Strings.Clients.edit)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(AppColor.textMuted)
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
                appState.openNewAppointment(from: .clientDetail)
            }
            actionChip(title: Strings.Clients.call, isPrimary: false) {}
            actionChip(title: Strings.Clients.whatsApp, isPrimary: false) {}
        }
    }

    private func actionChip(title: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(isPrimary ? .white : AppColor.textSecondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(isPrimary ? AppColor.brand : Color.white)
                .clipShape(Capsule())
        }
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
    let state = AppState()
    state.selectedClientID = ClientMocks.all.first?.id
    return ClientDetailView().environmentObject(state)
}
