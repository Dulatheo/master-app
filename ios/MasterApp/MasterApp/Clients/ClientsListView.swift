import SwiftUI

/// Searchable client roster with native navigation and standalone client creation.
struct ClientsListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var selectedSegment: ClientSegment?
    @State private var searchText = ""
    @State private var isAddingClient = false

    private var filteredClients: [Client] {
        appState.clients.filter {
            (selectedSegment == nil || $0.segment == selectedSegment)
                && $0.matches(search: searchText)
        }
    }

    private var showsNoClients: Bool {
        appState.clients.isEmpty && selectedSegment == nil && searchText.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
            ScrollView {
                if appState.clientsLoading {
                    ProgressView()
                        .tint(AppColor.brand)
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                } else if showsNoClients {
                    noClientsState
                        .frame(maxWidth: .infinity, minHeight: geometry.size.height)
                } else {
                VStack(alignment: .leading, spacing: 0) {
                    Text(Strings.Clients.subtitle(count: appState.clients.count, newCount: appState.clients.filter { $0.segment == .new }.count))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)

                    filterChips
                        .padding(.top, 12)

                    LazyVStack(spacing: 8) {
                        ForEach(filteredClients) { client in
                            clientRow(client)
                        }
                        if filteredClients.isEmpty {
                            emptyState
                        }
                    }
                    .padding(.top, 14)
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.top, Spacing.sm)
                .padding(.bottom, Spacing.lg)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await appState.loadClients() }
            .task { await appState.loadClients() }
            }
            .background(AppColor.screenBackground.ignoresSafeArea())
            .navigationTitle(Strings.Clients.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { isAddingClient = true } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel(Strings.AddClient.title)
                }
            }
            .searchable(text: $searchText, placement: .navigationBarDrawer(displayMode: .always),
                        prompt: Strings.Clients.searchPlaceholder)
            .navigationDestination(for: Client.self) { client in
                ClientDetailView(client: client)
            }
            .sheet(isPresented: $isAddingClient) {
                AddClientView {
                    // Keep the newly added row visible even after a filtered search.
                    searchText = ""
                    selectedSegment = nil
                }
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var noClientsState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.2")
                .font(.system(size: 34))
                .foregroundColor(AppColor.textMuted)
            Text(L("clients.emptyTitle"))
                .font(AppFont.cardTitle)
                .foregroundColor(AppColor.ink)
            Text(L("clients.emptySubtitle"))
                .font(AppFont.body)
                .foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center)
            PrimaryButton(title: L("clients.addClient"), style: .brand) { isAddingClient = true }
                .frame(maxWidth: 260)
                .padding(.top, 6)
        }
        .padding(.horizontal, Spacing.xl)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "person.crop.circle.badge.questionmark")
                .font(.system(size: 32))
                .foregroundColor(AppColor.textMuted)
            Text(Strings.Clients.noResults)
                .font(AppFont.cardTitle)
                .foregroundColor(AppColor.ink)
            Text(Strings.Clients.noResultsHint)
                .font(AppFont.body)
                .foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center)
            Button(Strings.Clients.clearFilters) {
                searchText = ""
                selectedSegment = nil
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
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
                        Text(appState.usesBackend ? client.phone : "\(client.visitCount) \(Strings.Clients.visits) · \(client.lastVisit)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(AppColor.textSecondary)
                        if client.blocked {
                            Text(L("clients.blockedStatus"))
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.red)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.red.opacity(0.1))
                                .clipShape(Capsule())
                                .padding(.top, 4)
                        }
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
