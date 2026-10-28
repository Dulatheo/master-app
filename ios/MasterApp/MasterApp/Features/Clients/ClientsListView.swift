import SwiftUI

/// What the chips filter by: everyone not blocked, one group, or the blocked clients.
enum ClientFilter: Hashable {
    case all, group(ClientSegment), blocked
}

/// Searchable client roster (design "Клиенты"): group chips with counts, the
/// selected group's rule, and rows with each client's group. The navigation bar
/// and search field keep the app's native style.
struct ClientsListView: View {
    @EnvironmentObject private var appState: AppState
    @State private var filter: ClientFilter = .all
    @State private var searchText = ""
    @State private var isAddingClient = false
    @State private var pickingContact = false
    @State private var pickedContact: ContactDraft?
    @State private var confirmingContact: ContactDraft?

    private var active: [Client] { appState.clients.filter { !$0.blocked } }

    private var filteredClients: [Client] {
        appState.clients.filter { client in
            let inFilter: Bool
            switch filter {
            case .all: inFilter = !client.blocked
            case .group(let group): inFilter = !client.blocked && client.segment == group
            case .blocked: inFilter = client.blocked
            }
            return inFilter && client.matches(search: searchText)
        }
    }

    /// The server's counts when it sent them; otherwise counted here (previews).
    private func count(_ filter: ClientFilter) -> Int {
        let counts = appState.clientGroupCounts
        switch filter {
        case .all: return counts?.all ?? active.count
        case .group(let group): return counts?.count(group) ?? active.filter { $0.segment == group }.count
        case .blocked: return counts?.blocked ?? appState.clients.filter(\.blocked).count
        }
    }

    private var showsNoClients: Bool {
        appState.clients.isEmpty && filter == .all && searchText.trimmingCharacters(in: .whitespaces).isEmpty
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
                    Text(String(format: L("clients.subtitle"), Plural.clients(count(.all)), count(.group(.new))))
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                        .padding(.horizontal, Spacing.lg)

                    filterChips
                        .padding(.top, 12)

                    if let rule = ruleStrip {
                        rule.padding(.horizontal, 16).padding(.top, 10)
                    }

                    LazyVStack(spacing: 7) {
                        ForEach(filteredClients) { client in
                            clientRow(client)
                        }
                        if filteredClients.isEmpty {
                            emptyState
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
                }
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
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { pickingContact = true } label: {
                        Image("ContactsGlyph")
                    }
                    .accessibilityLabel(L("clients.fromContacts"))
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
            // The picker closes first; the confirmation sheet opens once it is gone.
            .sheet(isPresented: $pickingContact, onDismiss: {
                confirmingContact = pickedContact
                pickedContact = nil
            }) {
                ClientContactPicker(onSelect: { name, phone in
                    pickedContact = ContactDraft(name: name, phone: phone)
                    pickingContact = false
                }, onCancel: { pickingContact = false })
            }
            .background(Color.clear.sheet(item: $confirmingContact) { draft in
                AddContactSheet(draft: draft) {
                    searchText = ""
                    filter = .all
                }
            })
            .sheet(isPresented: $isAddingClient) {
                AddClientView {
                    // Keep the newly added row visible even after a filtered search.
                    searchText = ""
                    filter = .all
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
        Text(Strings.Clients.noResults)
            .font(.system(size: 14))
            .foregroundColor(AppColor.textMuted)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 56)
            .padding(.horizontal, 20)
    }

    // MARK: Filters

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                chip(.all, title: Strings.Clients.filterAll, dot: nil)
                ForEach(ClientSegment.allCases, id: \.self) { group in
                    chip(.group(group), title: group.groupTitle, dot: ClientGroupStyle.of(group).dot)
                }
                chip(.blocked, title: L("clientGroups.blocked"), dot: ClientGroupStyle.blocked.dot)
            }
            .padding(.horizontal, 16)
        }
    }

    private func chip(_ value: ClientFilter, title: String, dot: Color?) -> some View {
        let selected = filter == value
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { filter = value }
        } label: {
            HStack(spacing: 7) {
                if let dot { Circle().fill(selected ? .white : dot).frame(width: 7, height: 7) }
                Text(title)
                Text("\(count(value))").opacity(0.7).monospacedDigit()
            }
            .font(.system(size: 12.5, weight: .semibold))
            .foregroundColor(selected ? .white : Self.chipText)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(Capsule().fill(selected ? AppColor.brand : AppColor.cardBackground))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private static let chipText = Color(hex: 0x5B646D)

    /// The selected group's rule from the saved thresholds, with a link to change them.
    private var ruleStrip: AnyView? {
        let groups = appState.clientGroups
        let text: String
        let style: ClientGroupStyle
        switch filter {
        case .all: return nil
        case .blocked:
            text = L("clients.ruleBlocked"); style = .blocked
        case .group(.new):
            text = String(format: L("clients.ruleNew"), Plural.days(groups.newDays)); style = .of(.new)
        case .group(.regular):
            text = String(format: L("clients.ruleRegular"), groups.regularVisits, Plural.days(groups.regularDays)); style = .of(.regular)
        case .group(.lapsed):
            text = String(format: L("clients.ruleLapsed"), Plural.days(groups.lapsedDays)); style = .of(.lapsed)
        }
        return AnyView(HStack(spacing: 10) {
            Text(text)
                .font(.system(size: 12.5))
                .foregroundColor(style.text)
                .frame(maxWidth: .infinity, alignment: .leading)
            if filter != .blocked {
                NavigationLink { ClientGroupsView() } label: {
                    Text(L("clients.ruleEdit"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .underline()
                        .foregroundColor(style.text)
                }
            }
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(style.fill)))
    }

    // MARK: Row

    private func clientRow(_ client: Client) -> some View {
        NavigationLink(value: client) {
            HStack(spacing: 13) {
                Text(client.initials)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(client.blocked ? AppColor.textMuted : AppColor.brand)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .fill(client.blocked ? Color(hex: 0xF2F2F2) : Color(hex: 0xEEF6F3)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(client.name)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(client.blocked ? AppColor.textSecondary : AppColor.ink)
                    Text(meta(client))
                        .font(.system(size: 12.5))
                        .foregroundColor(AppColor.textSecondary)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                // Inside a group every row shares it, so the pill shows only under All and Blocked.
                let status = filter == .all || filter == .blocked ? status(client) : nil
                if status != nil || client.discount != nil {
                    // The discount sits under the group pill, so the name keeps its width.
                    VStack(alignment: .trailing, spacing: 4) {
                        if let status { status }
                        if let discount = client.discount { DiscountBadge(text: discount.badge) }
                    }
                }
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(AppColor.cardBackground))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func status(_ client: Client) -> AnyView? {
        let style: ClientGroupStyle
        let title: String
        if client.blocked { style = .blocked; title = L("clients.blockedStatus") }
        else if let group = client.segment { style = .of(group); title = group.chipTitle }
        else { return nil }
        return AnyView(HStack(spacing: 5) {
            Circle().fill(style.dot).frame(width: 6, height: 6)
            Text(title)
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundColor(style.text)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Capsule().fill(style.fill))
        .fixedSize())
    }

    /// "14 визитов · последний 21 авг", "1 визит · первый визит 1 сент", or the phone before any visit.
    private func meta(_ client: Client) -> String {
        guard appState.usesBackend else { return "\(client.visitCount) \(Strings.Clients.visits) · \(client.lastVisit)" }
        guard client.visitCount > 0, let last = client.lastVisitAt else { return L("clients.noVisitsYet") }
        let visits = Plural.visits(client.visitCount)
        if client.visitCount == 1 { return String(format: L("clients.metaFirst"), visits, Self.shortDate(client.firstVisitAt ?? last)) }
        return String(format: L("clients.metaLast"), visits, Self.shortDate(last))
    }

    /// "21 авг": day and short month, without the period.
    static func shortDate(_ date: Date) -> String {
        let language = LocalizationManager.shared.currentLanguage
        let locale = language == .system ? Locale.current : Locale(identifier: language.rawValue)
        return date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.abbreviated)).replacingOccurrences(of: ".", with: "")
    }
}

#Preview {
    ClientsListView().environmentObject(AppState())
}
