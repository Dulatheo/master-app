import SwiftUI

/// Client roster: search bar (visual only), filter chips that actually
/// filter the mock list by segment, and the client rows themselves. Its
/// own `NavigationStack` pushes Client Detail -- so the tab bar (a sibling
/// of this view inside `MainTabShell`, not part of the stack) stays
/// visible there and the push/pop is a native animated stack transition
/// instead of an instant `AppState.screen` swap.
struct ClientsListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedSegment: ClientSegment?

    private var filteredClients: [Client] {
        guard let selectedSegment else { return appState.clients }
        return appState.clients.filter { $0.segment == selectedSegment }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header

                    searchBar
                        .padding(.top, 14)

                    filterChips
                        .padding(.top, 12)

                    VStack(spacing: 8) {
                        ForEach(filteredClients) { client in
                            clientRow(client)
                        }
                    }
                    .padding(.top, 14)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: Client.self) { client in
                ClientDetailView(client: client)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text(Strings.Clients.title)
                    .font(AppFont.listTitle)
                    .foregroundColor(AppColor.ink)
                Text(Strings.Clients.subtitle(count: appState.clients.count, newCount: appState.clients.filter { $0.segment == .new }.count))
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(AppColor.textSecondary)
            }
            Spacer()
            Button {
                appState.openNewAppointment()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(AppColor.brand)
                    .clipShape(Circle())
            }
        }
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundColor(AppColor.textMuted)
            Text(Strings.Clients.searchPlaceholder)
                .font(.system(size: 14))
                .foregroundColor(AppColor.textMuted)
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(Color.white)
        .clipShape(Capsule())
    }

    private var filterChips: some View {
        FlowLayout(spacing: 7) {
            PillChip(title: Strings.Clients.filterAll, isSelected: selectedSegment == nil) {
                selectedSegment = nil
            }
            ForEach(ClientSegment.allCases, id: \.self) { segment in
                PillChip(title: segment.chipTitle, isSelected: selectedSegment == segment) {
                    selectedSegment = segment
                }
            }
        }
    }

    private func clientRow(_ client: Client) -> some View {
        NavigationLink(value: client) {
            Card(radius: Radius.cardSmall, padding: 13) {
                HStack(spacing: 12) {
                    Text(client.initials)
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .frame(width: 46, height: 46)
                        .background(AppColor.brandTint)
                        .clipShape(Circle())

                    VStack(alignment: .leading, spacing: 2) {
                        Text(client.name)
                            .font(AppFont.rowTitle)
                            .foregroundColor(AppColor.ink)
                        Text("\(client.visitCount) \(Strings.Clients.visits) · \(client.lastVisit)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(AppColor.textSecondary)
                    }

                    Spacer()

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(AppColor.chevron)
                }
            }
        }
        .buttonStyle(.plain)
    }
}

#Preview {
    ClientsListView().environmentObject(AppState())
}
