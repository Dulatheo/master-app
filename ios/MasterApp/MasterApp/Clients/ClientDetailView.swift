import SwiftUI

/// Client card (design "Карточка клиента"): contact and group, the next visit,
/// an editable note, totals over completed visits, and the visit history with
/// "Repeat". The navigation bar keeps the app's native style; "•••" opens the
/// system menu. Pushed onto `ClientsListView`'s `NavigationStack`.
struct ClientDetailView: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.openURL) private var openURL
    @State private var contactUnavailable = false
    @State private var confirmBlock = false
    @State private var actionFailed = false
    @State private var editingNote = false
    @State private var noteDraft = ""
    @State private var noteExpanded = false
    @State private var editingDetails = false
    @State private var editingDiscount = false
    @State private var historyFilter: HistoryFilter = .all
    @State private var showAllHistory = false
    @FocusState private var noteFocused: Bool
    private let initialClient: Client
    private let allowBooking: Bool
    init(client: Client, allowBooking: Bool = true) { initialClient = client; self.allowBooking = allowBooking }
    private var client: Client { appState.clients.first { $0.id == initialClient.id } ?? initialClient }
    private var card: ClientCardPage? { appState.clientCard?.client.id == client.id ? appState.clientCard : nil }
    private var canBook: Bool { allowBooking && !client.blocked }

    private static let label = Color(hex: 0x5B646D)
    private static let faint = Color(hex: 0x9AA2AA)
    private static let line = Color(hex: 0xEEF2F0)
    private static let rowLine = Color(hex: 0xF1F5F3)

    enum HistoryFilter { case all, cancelled, noShow, notes }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                header
                contactButtons
                if client.blocked { blockedBanner }
                upcoming
                noteCard
                if let discount = client.discount { discountCard(discount) }
                if let stats = card?.stats, stats.visitCount > 0 { statsCard(stats) }
                history
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 18)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(client.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarColorScheme(.light, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .primaryAction) { menu }
        }
        .task(id: client.id) {
            async let card: Void = appState.loadClientCard(client.id)
            async let visits: Void = appState.loadClientVisits(client.id)
            _ = await (card, visits)
        }
        .refreshable {
            async let card: Void = appState.loadClientCard(client.id)
            async let visits: Void = appState.loadClientVisits(client.id)
            _ = await (card, visits)
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .sheet(isPresented: $editingDetails) {
            ClientEditSheet(client: client).environmentObject(appState)
        }
        .sheet(isPresented: $editingDiscount) {
            ClientDiscountSheet(client: client).environmentObject(appState)
        }
        .alert(L(client.blocked ? "clients.unblockQuestion" : "clients.blockQuestion"), isPresented: $confirmBlock) {
            Button(L(client.blocked ? "clients.unblock" : "clients.block"), role: client.blocked ? nil : .destructive) { toggleBlock() }
            Button(Strings.Registration.cancel, role: .cancel) {}
        } message: { Text(L(client.blocked ? "clients.unblockHint" : "clients.blockHint")) }
        .alert(L("backend.errorTitle"), isPresented: $actionFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
        .alert(Strings.Clients.contactUnavailableTitle, isPresented: $contactUnavailable) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(Strings.Clients.contactUnavailableMessage) }
    }

    // MARK: - Menu

    /// The system context menu: book, edit details, block or unblock.
    private var menu: some View {
        Menu {
            if canBook {
                Button { appState.openNewAppointment(client: client) } label: { Label(L("clientCard.bookMenu"), systemImage: "calendar.badge.plus") }
            }
            Button { editingDetails = true } label: { Label(L("clientCard.edit"), systemImage: "pencil") }
            Button { editingDiscount = true } label: {
                Label(L(client.discount == nil ? "discount.menuAdd" : "discount.menuEdit"), systemImage: "tag")
            }
            if appState.usesBackend {
                if client.blocked {
                    Button { toggleBlock() } label: { Label(L("clients.unblock"), systemImage: "lock.open") }
                } else {
                    Button(role: .destructive) { confirmBlock = true } label: { Label(L("clients.block"), systemImage: "hand.raised") }
                }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel(L("clientCard.edit"))
    }

    private func toggleBlock() {
        let blocking = !client.blocked
        Task {
            if await appState.setClientBlocked(client, blocked: blocking) {
                SuccessBanner.show(L(blocking ? "banner.clientBlocked" : "banner.clientUnblocked"))
                await appState.loadClientCard(client.id)
            } else { actionFailed = true }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            Text(client.initials)
                .font(.system(size: 20, weight: .semibold))
                .foregroundColor(client.blocked ? Self.faint : AppColor.brand)
                .frame(width: 64, height: 64)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(client.blocked ? Color(hex: 0xF2F2F2) : Color(hex: 0xEEF6F3)))
            VStack(alignment: .leading, spacing: 3) {
                Text(client.name)
                    .font(.system(size: 21, weight: .bold))
                    .foregroundColor(AppColor.ink)
                Text(ContactPhoneFormat.format(client.phone))
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.textSecondary)
                if statusPill != nil || client.discount != nil {
                    HStack(spacing: 6) {
                        if let pill = statusPill { pill }
                        if let discount = client.discount { DiscountBadge(text: discount.badge) }
                    }
                    .padding(.top, 5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.top, 14)
        .padding(.horizontal, 4)
        .padding(.bottom, 6)
    }

    private var statusPill: AnyView? {
        let style: ClientGroupStyle
        let title: String
        if client.blocked { style = .blocked; title = L("clients.blockedStatus") }
        else if let group = client.segment { style = .of(group); title = group.chipTitle }
        else { return nil }
        return AnyView(Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(style.text)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Capsule().fill(style.fill)))
    }

    private var contactButtons: some View {
        HStack(spacing: 8) {
            pill(Strings.Clients.whatsApp, foreground: .white, background: AppColor.brand) { contact("https://wa.me/\(Client.phoneDigits(client.phone))") }
            pill(Strings.Clients.call, foreground: Color(hex: 0x0B7A58), background: AppColor.cardBackground) { contact("tel:+\(Client.phoneDigits(client.phone))") }
        }
        .padding(.bottom, 2)
    }

    private func contact(_ address: String) {
        guard let url = URL(string: address) else { return }
        openURL(url) { accepted in contactUnavailable = !accepted }
    }

    private func pill(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 13)
                .background(Capsule().fill(background))
        }
        .buttonStyle(.plain)
    }

    private var blockedBanner: some View {
        HStack(spacing: 12) {
            Text(L("clientCard.blockedBanner"))
                .font(.system(size: 13))
                .foregroundColor(Color(hex: 0x8F3F20))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(L("clients.unblockShort")) { toggleBlock() }
                .font(.system(size: 13, weight: .semibold))
                .underline()
                .foregroundColor(ClientGroupStyle.blocked.text)
                .disabled(appState.isBusy)
        }
        .padding(.vertical, 13)
        .padding(.horizontal, 16)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ClientGroupStyle.blocked.fill))
    }

    // MARK: - Next visit

    private var nextBooking: Booking? {
        if let next = card?.next, let booking = appState.booking(id: next.id),
           !appState.cancelledAppointmentIDs.contains(booking.id) { return booking }
        return appState.bookings
            .filter { $0.clientPhone == client.phone && $0.end > Date() && appState.appointmentStatus($0).isOff == false }
            .min { $0.start < $1.start }
    }

    @ViewBuilder private var upcoming: some View {
        if let booking = nextBooking {
            VStack(alignment: .leading, spacing: 0) {
                eyebrow(L("clientCard.upcoming"))
                Text("\(Self.longDay(booking.start)) · \(BookingCalendar.time(booking.start)) – \(BookingCalendar.time(booking.end))")
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 7)
                HStack(spacing: 12) {
                    HStack(spacing: 8) {
                        Circle().fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0])).frame(width: 8, height: 8)
                        Text(booking.services.map(\.name).joined(separator: " + ")).lineLimit(1)
                    }
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(AppColor.ink)
                    Spacer(minLength: 0)
                    Text(BookingCalendar.money(booking.price)).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink)
                }
                .padding(.top, 9)
                if let place = booking.workplace?.label {
                    Text(place).font(.system(size: 12.5)).foregroundColor(AppColor.textSecondary).padding(.top, 5)
                }
            }
            .padding(.vertical, 15)
            .padding(.horizontal, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
            .modifier(AppointmentDetailOnTap(bookingID: booking.id))
        } else if card != nil || !appState.usesBackend {
            HStack(spacing: 12) {
                Text(L("clientCard.noUpcoming")).font(.system(size: 14)).foregroundColor(AppColor.textSecondary)
                Spacer(minLength: 0)
                if canBook {
                    Button(L("clientCard.book")) { appState.openNewAppointment(client: client) }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(Color(hex: 0x0B7A58))
                        .padding(.vertical, 9)
                        .padding(.horizontal, 14)
                        .background(Capsule().fill(Color(hex: 0xE3F3EC)))
                        .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 14)
            .padding(.leading, 18)
            .padding(.trailing, 16)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color(hex: 0xCFDAD5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
        }
    }

    // MARK: - Note

    private var note: String { (card?.client.note ?? client.note ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }

    private var noteCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                eyebrow(L("clientCard.note"))
                Spacer()
                Image(systemName: "pencil").font(.system(size: 13, weight: .medium)).foregroundColor(Self.faint)
            }
            if editingNote {
                TextEditor(text: $noteDraft)
                    .focused($noteFocused)
                    .font(.system(size: 14))
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 110)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xF6F9F8)))
                    .padding(.top, 10)
                HStack(spacing: 8) {
                    pill(L("clientCard.cancel"), foreground: Self.label, background: AppColor.screenBackground) {
                        withAnimation(.easeInOut(duration: 0.2)) { editingNote = false }
                    }
                    pill(L("clientCard.save"), foreground: .white, background: AppColor.brand) { saveNote() }
                        .disabled(appState.isBusy)
                }
                .padding(.top, 10)
            } else if note.isEmpty {
                Text(L("clientCard.notePlaceholder"))
                    .font(.system(size: 14))
                    .lineSpacing(3)
                    .foregroundColor(Self.faint)
                    .padding(.top, 7)
            } else {
                Text(note)
                    .font(.system(size: 14))
                    .lineSpacing(4)
                    .foregroundColor(AppColor.ink)
                    .lineLimit(noteExpanded ? nil : 4)
                    .padding(.top, 7)
                if !noteExpanded && note.count > 160 || note.filter({ $0 == "\n" }).count >= 4 && !noteExpanded {
                    Button(L("clientCard.more")) { withAnimation { noteExpanded = true } }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(AppColor.brand)
                        .padding(.top, 4)
                }
            }
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !editingNote, appState.usesBackend else { return }
            noteDraft = note
            withAnimation(.easeInOut(duration: 0.2)) { editingNote = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { noteFocused = true }
        }
    }

    private func saveNote() {
        let text = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            if await appState.updateClient(client, name: client.name, phone: client.phone, note: text) {
                noteFocused = false
                withAnimation(.easeInOut(duration: 0.2)) { editingNote = false }
                SuccessBanner.show(L("banner.noteSaved"))
            } else { actionFailed = true }
        }
    }

    // MARK: - Stats

    /// "Персональная скидка": between the note and the totals; tap to edit.
    private func discountCard(_ discount: ClientDiscount) -> some View {
        Button { editingDiscount = true } label: {
            HStack(spacing: 14) {
                Text(discount.badge)
                    .font(.system(size: discount.badge.count <= 4 ? 21 : 15, weight: .heavy))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundColor(DiscountStyle.text)
                    .frame(width: 64, height: 52)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(DiscountStyle.fill))
                VStack(alignment: .leading, spacing: 2) {
                    eyebrow(L("discount.title"))
                    if let note = discount.note, !note.isEmpty {
                        Text(note).font(.system(size: 14)).foregroundColor(AppColor.ink).padding(.top, 3)
                    }
                    Text(L("discount.allServices")).font(.system(size: 12)).foregroundColor(Self.faint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "pencil").font(.system(size: 14, weight: .medium)).foregroundColor(Self.faint)
            }
            .padding(.vertical, 15)
            .padding(.horizontal, 18)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("client-discount")
    }

    private func statsCard(_ stats: ClientCardPage.Stats) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                stat("\(stats.visitCount)", Plural.visitWord(stats.visitCount))
                Rectangle().fill(Self.line).frame(width: 1, height: 40)
                stat(Self.number(stats.totalMinor / 100), L("clientCard.sum"))
                Rectangle().fill(Self.line).frame(width: 1, height: 40)
                stat(Self.number(Int((Double(stats.averageMinor) / 10_000).rounded()) * 100), L("clientCard.average"))
            }
            VStack(alignment: .leading, spacing: 6) {
                if let weeks = stats.intervalWeeks, let top = stats.topService {
                    Text((weeks == 1 ? L("clientCard.everyWeek") : String(format: L("clientCard.everyWeeks"), Plural.weeks(weeks)))
                         + String(format: L("clientCard.topService"), top))
                        .font(.system(size: 13))
                        .foregroundColor(Self.label)
                }
                if let first = stats.firstVisitAt {
                    Text(String(format: L("clientCard.firstVisit"), Self.shortDay(first, year: true))
                         + (stats.visitCount > 1 ? stats.lastVisitAt.map { String(format: L("clientCard.lastVisit"), Self.shortDay($0, year: true)) } ?? "" : ""))
                        .font(.system(size: 11.5))
                        .foregroundColor(Self.faint)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 12)
            .overlay(alignment: .top) { Rectangle().fill(Self.line).frame(height: 1) }
            .padding(.top, 14)
            .padding(.horizontal, 10)
        }
        .padding(.top, 16)
        .padding(.bottom, 14)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 4) {
            Text(value).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundColor(AppColor.ink)
            Text(label).font(.system(size: 11, weight: .medium)).foregroundColor(Self.faint)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - History

    /// Past visits: completed, missed, and cancellations whose time has come.
    private var pastVisits: [Booking] {
        appState.bookings
            .filter { $0.clientPhone == client.phone && !$0.isPending }
            .filter { booking in
                switch appState.appointmentStatus(booking) {
                case .done, .noShow: return true
                case .cancelled: return booking.start <= Date()
                default: return false
                }
            }
            .sorted { $0.start > $1.start }
    }

    private func matches(_ booking: Booking, _ filter: HistoryFilter) -> Bool {
        switch filter {
        case .all: return true
        case .cancelled: return appState.appointmentStatus(booking) == .cancelled
        case .noShow: return appState.appointmentStatus(booking) == .noShow
        case .notes: return !booking.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private var history: some View {
        let all = pastVisits
        let filtered = all.filter { matches($0, historyFilter) }
        let shown = showAllHistory ? filtered : Array(filtered.prefix(5))
        return VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text(L("clientCard.history")).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
                Spacer()
                if !all.isEmpty { Text("\(all.count)").font(.system(size: 13, weight: .medium)).foregroundColor(Self.faint) }
            }
            .padding(.horizontal, 6)
            .padding(.top, 10)
            .padding(.bottom, 8)
            if !all.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        filterChip(.all, L("clientCard.filterAll"), all.count)
                        filterChip(.cancelled, L("clientCard.filterCancelled"), all.filter { matches($0, .cancelled) }.count)
                        filterChip(.noShow, L("clientCard.filterNoShow"), all.filter { matches($0, .noShow) }.count)
                        filterChip(.notes, L("clientCard.filterNotes"), all.filter { matches($0, .notes) }.count)
                    }
                }
                .padding(.bottom, 10)
            }
            if filtered.isEmpty {
                Text(L(historyFilter == .cancelled ? "clientCard.emptyCancelled" : historyFilter == .noShow ? "clientCard.emptyNoShow"
                    : historyFilter == .notes ? "clientCard.emptyNotes" : "clientCard.empty"))
                    .font(.system(size: 14))
                    .foregroundColor(Self.faint)
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(shown.enumerated()), id: \.element.id) { index, booking in
                        historyRow(booking)
                            .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Self.rowLine).frame(height: 1) } }
                    }
                    if filtered.count > 5 {
                        Button(showAllHistory ? L("clientCard.collapse") : String(format: L("clientCard.showAll"), filtered.count)) {
                            withAnimation(.easeInOut(duration: 0.2)) { showAllHistory.toggle() }
                        }
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(AppColor.brand)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .overlay(alignment: .top) { Rectangle().fill(Self.rowLine).frame(height: 1) }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
            }
        }
    }

    private func filterChip(_ filter: HistoryFilter, _ title: String, _ count: Int) -> some View {
        let selected = historyFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.2)) { historyFilter = filter; showAllHistory = false }
        } label: {
            HStack(spacing: 6) {
                Text(title)
                Text("\(count)").font(.system(size: 12, weight: .medium)).opacity(0.7)
            }
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(selected ? .white : Self.label)
            .padding(.horizontal, 13)
            .padding(.vertical, 7)
            .background(Capsule().fill(selected ? AppColor.ink : AppColor.cardBackground))
        }
        .buttonStyle(.plain)
    }

    private func historyRow(_ booking: Booking) -> some View {
        let status = appState.appointmentStatus(booking)
        let off = status.isOff
        let year = BookingCalendar.calendar.component(.year, from: booking.start)
        let otherYear = year != BookingCalendar.calendar.component(.year, from: Date())
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(Self.shortDay(booking.start, year: false)).font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                    if otherYear { Text("\(year)").font(.system(size: 11)).foregroundColor(Self.faint) }
                }
                .fixedSize()
                .frame(minWidth: 48, alignment: .leading)
                RoundedRectangle(cornerRadius: 2)
                    .fill(off ? Color(hex: 0xC3CBC7) : ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                    .frame(width: 3)
                VStack(alignment: .leading, spacing: 2) {
                    Text(booking.services.map(\.name).joined(separator: " + "))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(off ? Self.label : AppColor.ink)
                        .lineLimit(2)
                    Text(BookingCalendar.money(booking.price))
                        .font(.system(size: 12.5))
                        .foregroundColor(AppColor.textSecondary)
                        .strikethrough(off)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .trailing, spacing: 6) {
                    statusTag(status)
                    if status == .done && canBook {
                        Button(L("clientCard.repeat")) {
                            appState.openNewAppointment(client: client, services: appState.repeatServices(of: booking))
                        }
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Color(hex: 0x0B7A58))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(Capsule().strokeBorder(Color(hex: 0xCFE5DA), lineWidth: 1))
                        .buttonStyle(.plain)
                    }
                }
                .fixedSize()
            }
            .fixedSize(horizontal: false, vertical: true)
            let note = booking.note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !note.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    // Icon under the date column, text aligned with the service name.
                    Image(systemName: "note.text")
                        .font(.system(size: 11))
                        .foregroundColor(Self.faint)
                        .frame(width: 71, alignment: .trailing)
                        .padding(.trailing, 0)
                        .offset(x: -10)
                    Text(note)
                        .font(.system(size: 12.5))
                        .italic()
                        .foregroundColor(AppColor.textSecondary)
                        .lineLimit(2)
                }
            }
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .modifier(AppointmentDetailOnTap(bookingID: booking.id))
    }

    private func statusTag(_ status: AppointmentStatus) -> some View {
        let (title, fill, text): (String, Color, Color) = {
            switch status {
            case .cancelled: return (L("history.statusCancelled"), Color(hex: 0xF1F3F5), Color(hex: 0x7B848D))
            case .noShow: return (L("history.statusNoShow"), Color(hex: 0xFBEAE3), Color(hex: 0xB0532F))
            default: return (L("clientCard.statusDone"), Color(hex: 0xE3F3EC), Color(hex: 0x0B7A58))
            }
        }()
        return Text(title)
            .font(.system(size: 11, weight: .semibold))
            .foregroundColor(text)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(fill))
    }

    // MARK: - Helpers

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .tracking(1)
            .foregroundColor(Self.faint)
    }

    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "пт, 24 октября".
    static func longDay(_ date: Date) -> String {
        let style = BookingCalendar.formatStyle.locale(locale)
        let raw = date.formatted(style.weekday(.abbreviated)).replacingOccurrences(of: ".", with: "")
        let weekday = locale.identifier.hasPrefix("en") ? raw : raw.lowercased(with: locale)
        return "\(weekday), \(date.formatted(style.day().month(.wide)))"
    }

    /// "21 авг", with the year when it isn't this year and `year` is set.
    static func shortDay(_ date: Date, year: Bool) -> String {
        let style = BookingCalendar.formatStyle.locale(locale)
        let calendar = BookingCalendar.calendar
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: Date())
        let text = year && !sameYear ? date.formatted(style.day().month(.abbreviated).year()) : date.formatted(style.day().month(.abbreviated))
        return text.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: " г", with: "")
    }

    /// "58 000": grouped by spaces.
    static func number(_ value: Int) -> String {
        BookingCalendar.money(value).replacingOccurrences(of: " ₸", with: "")
    }
}

/// "Изменить данные": name, phone and the note.
private struct ClientEditSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let client: Client
    @State private var name: String
    @State private var phone: String
    @State private var note: String
    @State private var failed = false

    init(client: Client) {
        self.client = client
        _name = State(initialValue: client.name)
        _phone = State(initialValue: ContactPhoneFormat.format(client.phone))
        _note = State(initialValue: client.note ?? "")
    }

    private var valid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && (7...15).contains(Client.phoneDigits(phone).count)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("addClient.name")) {
                    TextField(L("addClient.namePlaceholder"), text: $name).textContentType(.name)
                }
                Section(L("addClient.phone")) {
                    TextField(L("addClient.phonePlaceholder"), text: $phone)
                        .keyboardType(.phonePad)
                        .onChange(of: phone) { value in
                            let formatted = ContactPhoneFormat.format(value)
                            if formatted != phone { phone = formatted }
                        }
                }
                Section(L("clientCard.note")) {
                    TextField(L("clientCard.notePlaceholder"), text: $note, axis: .vertical).lineLimit(3...8)
                }
            }
            .scrollContentBackground(.hidden)
            .background(AppColor.screenBackground)
            .navigationTitle(L("clientCard.editTitle"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(L("addClient.cancel")) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("clientCard.save")) {
                        Task {
                            let number = BackendContact.normalizedPhone(phone)
                            if await appState.updateClient(client, name: name.trimmingCharacters(in: .whitespacesAndNewlines), phone: number,
                                                           note: note.trimmingCharacters(in: .whitespacesAndNewlines)) {
                                dismiss()
                                SuccessBanner.show(L("banner.clientUpdated"))
                            } else { failed = true }
                        }
                    }
                    .disabled(!valid || appState.isBusy)
                }
            }
            .alert(L("backend.errorTitle"), isPresented: $failed) {
                Button(Strings.Registration.done, role: .cancel) {}
            } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }
}

#Preview {
    NavigationStack { ClientDetailView(client: ClientMocks.all[0]).environmentObject(AppState()) }
}
