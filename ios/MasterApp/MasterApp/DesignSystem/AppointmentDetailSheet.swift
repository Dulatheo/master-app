import SwiftUI

/// Where an appointment stands right now. Drives the status pill, list row
/// styling and the one action the details sheet offers.
extension AppointmentStatus {
    var foreground: Color {
        switch self {
        case .pending, .upcoming: return Color(hex: 0x2F6FBF)
        case .done: return AppColor.brandTintText
        case .cancelled: return AppColor.textSecondary
        case .noShow: return Color(hex: 0xB0532F)
        }
    }
    var background: Color {
        switch self {
        case .pending, .upcoming: return Color(hex: 0xE6EFFB)
        case .done: return AppColor.brandTint
        case .cancelled: return Color(hex: 0xF1F3F5)
        case .noShow: return Color(hex: 0xFBEAE3)
        }
    }
}

/// Status capsule used in lists and in the details sheet header.
struct AppointmentStatusPill: View {
    let status: AppointmentStatus
    var large = false

    var body: some View {
        Text(status.title)
            .font(.system(size: large ? 12 : 10.5, weight: .semibold))
            .foregroundColor(status.foreground)
            .lineLimit(1)
            .padding(.horizontal, large ? 10 : 8)
            .padding(.vertical, large ? 4 : 2)
            .background(Capsule().fill(status.background))
    }
}

/// One row of an appointment list (Home and the Schedule list), as in the
/// design: service stripe, time tile, client and service, price, and a status
/// tag for cancelled / missed / unconfirmed visits. Details live in the sheet.
struct AppointmentRow: View {
    let time: String
    let title: String
    let subtitle: String
    let price: String?
    var color: String = ServicePalette.colors[0]
    var status: AppointmentStatus? = nil
    var isBreak = false

    static let offCard = Color(hex: 0xF7F9F8)
    static let offBorder = Color(hex: 0xD5DDD9)
    static let offStripe = Color(hex: 0xC3CBC7)

    var body: some View {
        let off = status?.isOff ?? false
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(off || isBreak ? Self.offStripe : ServicePalette.display(color))
                .frame(width: 4)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 2)
            Text(time)
                .font(.system(size: 12, weight: .bold))
                .strikethrough(off)
                .foregroundColor(off ? AppColor.textMuted : AppColor.ink)
                .frame(width: 50, height: 42)
                .background(AppColor.screenBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .strikethrough(off)
                    .foregroundColor(off ? AppColor.textSecondary : AppColor.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if let price {
                    Text(price)
                        .font(.system(size: 12, weight: .semibold))
                        .strikethrough(off)
                        .foregroundColor(AppColor.textSecondary)
                }
                if let status, off || status == .pending { AppointmentStatusPill(status: status) }
            }
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(off ? Self.offCard : AppColor.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            if off {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Self.offBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
    }
}

/// Tapping the row opens `AppointmentDetailSheet`. Shared by Home, the
/// Schedule list and Appointment history so they all behave the same.
struct AppointmentDetailOnTap: ViewModifier {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var bookingsStore: BookingsStore
    let bookingID: UUID
    var isEnabled = true
    @State private var isPresented = false

    func body(content: Content) -> some View {
        // Preview mocks have no booking behind them; nothing to show.
        if isEnabled && bookingsStore.booking(id: bookingID) != nil {
            content
                .contentShape(Rectangle())
                .onTapGesture { isPresented = true }
                .accessibilityAddTraits(.isButton)
                .sheet(isPresented: $isPresented) {
                    AppointmentDetailSheet(bookingID: bookingID)
                        .appEnvironment(dependencies)
                }
        } else {
            content
        }
    }
}

/// Details of one appointment with the action that fits its status:
/// cancel an upcoming one, mark a finished one as a no-show, restore a
/// cancelled future one, or return a no-show to completed. Each action
/// (except restoring) asks for confirmation, then closes with a banner.
struct AppointmentDetailSheet: View {
    @EnvironmentObject private var bookingsStore: BookingsStore
    @EnvironmentObject private var clientsStore: ClientsStore
    @EnvironmentObject private var session: AuthSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let bookingID: UUID
    @State private var confirming = false
    @State private var saveFailed = false
    /// "В прошлый раз" opens that visit in place; "‹ Назад к записи" returns.
    @State private var shownID: UUID
    @State private var editingNote: Bool
    @State private var draft = ""
    @State private var pendingInsert: String?
    @State private var noteExpanded = false
    @State private var lastExpanded = false
    @State private var detent: PresentationDetent
    /// The sheet opens as tall as its content, so the actions at the bottom are always visible.
    @State private var contentHeight: CGFloat = 0
    @FocusState private var noteFocused: Bool
    /// "Стоимость" of a completed visit typed in place, grouped like every price field.
    @State private var editingAmount = false
    @State private var amountDraft = ""
    @FocusState private var amountFocused: Bool

    init(bookingID: UUID, startEditing: Bool = false) {
        self.bookingID = bookingID
        _shownID = State(initialValue: bookingID)
        _editingNote = State(initialValue: startEditing)
        _detent = State(initialValue: startEditing ? .large : .medium)
    }

    private static let label = Color(hex: 0x5B646D)
    private static let divider = Color(hex: 0xE6ECE9)
    private static let warningText = Color(hex: 0xB0532F)
    private static let warningTint = Color(hex: 0xFBEAE3)
    private static let warningFill = Color(hex: 0xD9653B)
    private static let faint = Color(hex: 0x9AA2AA)
    private static let secondary = Color(hex: 0x7B848D)
    private static let chipBorder = Color(hex: 0xCFE5DA)
    private static let darkGreen = Color(hex: 0x0B7A58)

    private var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    var body: some View {
        Group {
            if let booking = bookingsStore.booking(id: shownID) ?? bookingsStore.booking(id: bookingID) {
                let status = bookingsStore.appointmentStatus(booking)
                if editingNote { noteEditor(booking, status: status) } else { content(booking, status: status) }
            }
        }
        .task(id: bookingID) { await loadClientHistory() }
        .onAppear { if editingNote { startEditing() } }
        .presentationDetents([fitted, .large], selection: $detent)
        .onChange(of: contentHeight) { _ in if !editingNote { detent = fitted } }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }

    private var fitted: PresentationDetent {
        contentHeight > 0 ? .height(contentHeight) : .medium
    }

    private func content(_ booking: Booking, status: AppointmentStatus) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if shownID != bookingID {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { shownID = bookingID; noteExpanded = false } } label: {
                        Text("‹ " + L("visitNote.back")).font(.system(size: 13.5, weight: .semibold)).foregroundColor(AppColor.brand)
                    }
                    .buttonStyle(.plain)
                    .padding(.bottom, 12)
                }
                header(booking, status: status)
                details(booking, status: status).padding(.top, 18)
                if booking.start > Date(), status == .upcoming || status == .pending { history(booking) }
                if !booking.customerNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(L("visitNote.customerComment")).font(.system(size: 11.5, weight: .semibold)).foregroundColor(Self.faint)
                        Text("«\(booking.customerNote.trimmingCharacters(in: .whitespacesAndNewlines))»")
                            .font(.system(size: 13.5)).italic().lineSpacing(5).foregroundColor(Self.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 14)
                }
                noteBlock(booking, status: status).padding(.top, 14)
                actions(booking, status: status).padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { contentHeight = proxy.size.height }
                    .onChange(of: proxy.size.height) { contentHeight = $0 }
            })
        }
        .background(Color.white.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: confirming)
    }

    // MARK: Visit note

    private func hint(for booking: Booking) -> String {
        L(booking.start <= Date() ? "visitNote.hintAfter" : "visitNote.hintBefore")
    }

    private func eyebrow(_ text: String) -> some View {
        Text(text.uppercased()).font(.system(size: 10, weight: .semibold)).tracking(1).foregroundColor(Self.faint)
    }

    @ViewBuilder private func noteBlock(_ booking: Booking, status: AppointmentStatus) -> some View {
        let note = booking.note.trimmingCharacters(in: .whitespacesAndNewlines)
        let editable = status != .cancelled
        if !note.isEmpty {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    eyebrow(L("clientCard.note"))
                    Spacer()
                    if editable { Image(systemName: "pencil").font(.system(size: 13, weight: .medium)).foregroundColor(Self.faint) }
                }
                ExpandableText(text: note, lines: 4, expanded: $noteExpanded)
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color(hex: 0xE3EBE7), lineWidth: 1.5))
            .contentShape(Rectangle())
            .onTapGesture { if editable { startEditing() } }
            .accessibilityIdentifier("visit-note")
        } else if editable {
            VStack(alignment: .leading, spacing: 10) {
                eyebrow(L("clientCard.note"))
                Text(hint(for: booking)).font(.system(size: 13.5)).foregroundColor(Self.faint)
                Text(L("visitNote.add"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(Self.darkGreen)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(AppColor.brandTint))
            }
            .padding(.horizontal, 16)
            .padding(.top, 13)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color(hex: 0xCFDAD5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
            .onTapGesture { startEditing() }
            .accessibilityIdentifier("visit-note-add")
        }
    }

    /// Future visit: the permanent note about the client and the last visit's note.
    @ViewBuilder private func history(_ booking: Booking) -> some View {
        let about = clientsStore.clientNote(for: booking)
        let last = bookingsStore.lastNotedVisit(before: booking)
        if about != nil || last != nil {
            VStack(spacing: 8) {
                if let about {
                    VStack(alignment: .leading, spacing: 4) {
                        Label(L("visitNote.aboutClient"), systemImage: "person.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(Color(hex: 0xA8691A))
                        Text(about).font(.system(size: 13.5)).lineSpacing(5).foregroundColor(AppColor.ink).lineLimit(2)
                    }
                    .padding(.horizontal, 14)
                    .padding(.top, 11)
                    .padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: 0xFFF7E6)))
                }
                if let last {
                    Button { withAnimation(.easeInOut(duration: 0.2)) { shownID = last.id; noteExpanded = false } } label: {
                        HStack(alignment: .top, spacing: 8) {
                            VStack(alignment: .leading, spacing: 4) {
                                eyebrow(String(format: L("visitNote.lastTime"), shortDay(last.start)))
                                Text(last.services.map(\.name).joined(separator: " + "))
                                    .font(.system(size: 12.5)).foregroundColor(Self.secondary).lineLimit(1)
                                ExpandableText(text: last.note.trimmingCharacters(in: .whitespacesAndNewlines), lines: 3, expanded: $lastExpanded, size: 13.5)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(Self.faint)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 11)
                        .padding(.bottom, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.screenBackground))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("visit-last-time")
                }
            }
            .padding(.top, 14)
        }
    }

    private func noteEditor(_ booking: Booking, status: AppointmentStatus) -> some View {
        let started = booking.start <= Date() && (status == .upcoming || status == .done)
        let when = booking.start.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(locale))
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(booking.clientName).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
                        Text(when.prefix(1).uppercased() + when.dropFirst() + " · " + BookingCalendar.time(booking.start))
                            .font(.system(size: 12.5)).foregroundColor(Self.secondary)
                    }
                    Spacer(minLength: 0)
                    AppointmentStatusPill(status: status, large: true)
                }
                eyebrow(L("clientCard.note")).padding(.top, 18)
                ZStack(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text(hint(for: booking)).font(.system(size: 14)).foregroundColor(Self.faint)
                            .padding(.horizontal, 14).padding(.vertical, 12)
                    }
                    NoteTextEditor(text: $draft, insert: $pendingInsert, focus: $noteFocused)
                        .font(.system(size: 14))
                        .lineSpacing(6)
                        .scrollContentBackground(.hidden)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .frame(minHeight: 112)
                        .accessibilityIdentifier("visit-note-field")
                }
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(hex: 0xF6F9F8)))
                .padding(.top, 8)
                if started {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(["visitNote.chipFormula", "visitNote.chipProducts", "visitNote.chipLength", "visitNote.chipNext"], id: \.self) { key in
                                Button { insert(L(key)) } label: {
                                    Text(L(key))
                                        .font(.system(size: 13, weight: .semibold))
                                        .foregroundColor(Self.darkGreen)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .overlay(Capsule().strokeBorder(Self.chipBorder, lineWidth: 1))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, 10)
                }
                Label(L("visitNote.private"), systemImage: "lock.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(Self.faint)
                    .padding(.top, 10)
                HStack(spacing: 8) {
                    actionButton(L("clientCard.cancel"), foreground: Self.label, background: AppColor.screenBackground) {
                        noteFocused = false
                        withAnimation(.easeInOut(duration: 0.2)) { editingNote = false; detent = fitted }
                    }
                    actionButton(L("clientCard.save"), foreground: .white, background: AppColor.brand) { saveNote(booking) }
                        .accessibilityIdentifier("visit-note-save")
                }
                .padding(.top, 16)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.never)
        .background(Color.white.ignoresSafeArea())
    }

    private func startEditing() {
        guard let booking = bookingsStore.booking(id: shownID) else { return }
        draft = booking.note.trimmingCharacters(in: .whitespacesAndNewlines)
        detent = .large
        withAnimation(.easeInOut(duration: 0.2)) { editingNote = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { noteFocused = true }
    }

    private func insert(_ prefix: String) { pendingInsert = prefix }

    private func saveNote(_ booking: Booking) {
        let note = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let removed = note.isEmpty && !booking.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        Task {
            if await bookingsStore.saveBookingNote(id: booking.id, note: note) {
                noteFocused = false
                withAnimation(.easeInOut(duration: 0.2)) { editingNote = false; detent = fitted }
                SuccessBanner.show(L(removed ? "banner.noteDeleted" : "banner.noteSaved"))
            } else {
                saveFailed = true
            }
        }
    }

    /// A future visit's "В прошлый раз" needs the client's earlier visits.
    private func loadClientHistory() async {
        guard let booking = bookingsStore.booking(id: bookingID), booking.start > Date() else { return }
        let digits = Client.phoneDigits(booking.clientPhone)
        let clients = clientsStore
        if !clients.isLoaded { await clients.load() }
        guard let client = clients.client(withPhoneDigits: digits) else { return }
        await bookingsStore.loadClientVisits(client.id)
    }

    private func shortDay(_ date: Date) -> String {
        date.formatted(BookingCalendar.formatStyle.locale(locale).day().month(.abbreviated)).replacingOccurrences(of: ".", with: "")
    }

    private func header(_ booking: Booking, status: AppointmentStatus) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(booking.clientName)
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.2)
                    .foregroundColor(AppColor.ink)
                if !booking.clientPhone.isEmpty {
                    Text(ContactPhoneFormat.format(booking.clientPhone))
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.textMuted)
                }
                if booking.clientConfirmed && (status == .upcoming || status == .pending) {
                    Label(Strings.Appointment.clientConfirmed, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(Self.darkGreen)
                        .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
            AppointmentStatusPill(status: status, large: true)
        }
    }

    private func details(_ booking: Booking, status: AppointmentStatus) -> some View {
        let style = BookingCalendar.formatStyle.locale(locale)
        let day = "\(booking.start.formatted(style.day().month(.abbreviated))), \(booking.start.formatted(style.weekday(.wide)))"
        let time = "\(BookingCalendar.time(booking.start)) – \(BookingCalendar.time(booking.end)) · \(Strings.Common.duration(booking.minutes))"
        return VStack(spacing: 0) {
            detailRow(L("history.detailService")) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                        .frame(width: 8, height: 8)
                    Text(booking.serviceNames).multilineTextAlignment(.trailing)
                }
            }
            divider
            detailRow(L("history.detailDate")) { Text(day) }
            divider
            detailRow(L("history.detailTime")) { Text(time) }
            divider
            if let place = booking.workplace?.label {
                detailRow(L("history.detailAddress")) { Text(place).multilineTextAlignment(.trailing) }
                divider
            }
            priceRow(booking, status: status)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AppColor.screenBackground))
    }

    // MARK: Price

    /// "Стоимость": a completed visit's amount can be changed in place with the pencil before the amount.
    @ViewBuilder private func priceRow(_ booking: Booking, status: AppointmentStatus) -> some View {
        let editable = status == .done && shownID == bookingID
        HStack(alignment: editingAmount ? .center : .firstTextBaseline, spacing: 12) {
            Text(L("history.detailPrice")).foregroundColor(Self.label)
            Spacer(minLength: 0)
            if editingAmount && editable { amountEditor(booking) } else {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if editable {
                        Button { startEditingAmount(booking) } label: {
                            Image(systemName: "pencil").font(.system(size: 13, weight: .medium)).foregroundColor(Self.faint)
                                .frame(width: 28, height: 28).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, -8)
                        .accessibilityLabel(L("appointment.amountEdit"))
                        .accessibilityIdentifier("visit-amount-edit")
                    }
                    priceValue(booking, status: status).fontWeight(.semibold).foregroundColor(AppColor.ink)
                }
            }
        }
        .font(.system(size: 13.5))
        .padding(.vertical, 11)
        if editingAmount && editable && booking.finalAmount != nil {
            HStack {
                Spacer(minLength: 0)
                Button { saveAmount(booking, reset: true) } label: {
                    Text(L("appointment.amountReset") + " · " + BookingCalendar.money(booking.calculatedPrice))
                        .font(.system(size: 12.5, weight: .semibold)).foregroundColor(AppColor.brand)
                }
                .buttonStyle(.plain)
                .disabled(session.isBusy)
                .accessibilityIdentifier("visit-amount-reset")
            }
            .padding(.bottom, 10)
        }
    }

    @ViewBuilder private func priceValue(_ booking: Booking, status: AppointmentStatus) -> some View {
        if booking.finalAmount != nil {
            VStack(alignment: .trailing, spacing: 2) {
                if booking.calculatedPrice != booking.price {
                    Text(BookingCalendar.money(booking.calculatedPrice)).font(.system(size: 12.5)).fontWeight(.regular)
                        .strikethrough().foregroundColor(AppColor.textMuted)
                }
                Text(BookingCalendar.money(booking.price)).fontWeight(.bold).accessibilityIdentifier("visit-amount")
                Text(L("appointment.amountChanged")).font(.system(size: 12, weight: .medium)).foregroundColor(Self.faint)
            }
        } else if let discount = booking.discount {
            VStack(alignment: .trailing, spacing: 2) {
                Text(BookingCalendar.money(booking.fullPrice)).font(.system(size: 12.5)).fontWeight(.regular)
                    .strikethrough().foregroundColor(AppColor.textMuted)
                Text(BookingCalendar.money(booking.price)).fontWeight(.bold).strikethrough(status.isOff)
                HStack(spacing: 4) {
                    PriceTagIcon()
                    Text(String(format: L("discount.detail"), "−" + BookingCalendar.money(discount.amount), discount.sourceTitle))
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DiscountStyle.text)
            }
        } else {
            Text(BookingCalendar.money(booking.price)).fontWeight(.bold).strikethrough(status.isOff)
        }
    }

    private func amountEditor(_ booking: Booking) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 4) {
                TextField("0", text: $amountDraft)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .monospacedDigit()
                    .focused($amountFocused)
                    .onChange(of: amountDraft) { text in
                        let clean = PriceInput.grouped(text, allowsZero: true)
                        if clean != text { amountDraft = clean }
                    }
                    .accessibilityIdentifier("visit-amount-field")
                Text("₸").foregroundColor(AppColor.textSecondary)
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(AppColor.ink)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: 150)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(AppColor.brand, lineWidth: 1.5))
            Button { stopEditingAmount() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).foregroundColor(Self.label)
                    .frame(width: 32, height: 32).background(Circle().fill(Color.white))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("appointment.amountCancel"))
            .accessibilityIdentifier("visit-amount-cancel")
            Button { saveAmount(booking) } label: {
                Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                    .frame(width: 32, height: 32).background(Circle().fill(AppColor.brand))
            }
            .buttonStyle(.plain)
            .disabled(PriceInput.tenge(amountDraft) == nil || session.isBusy)
            .opacity(PriceInput.tenge(amountDraft) == nil ? 0.5 : 1)
            .accessibilityLabel(L("appointment.amountSave"))
            .accessibilityIdentifier("visit-amount-save")
        }
    }

    private func startEditingAmount(_ booking: Booking) {
        amountDraft = PriceInput.grouped(String(booking.price), allowsZero: true)
        detent = .large
        withAnimation(.easeInOut(duration: 0.2)) { editingAmount = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { amountFocused = true }
    }

    private func stopEditingAmount() {
        amountFocused = false
        withAnimation(.easeInOut(duration: 0.2)) { editingAmount = false; detent = fitted }
    }

    /// The calculated price typed back counts as a reset, so the visit is not marked as changed.
    private func saveAmount(_ booking: Booking, reset: Bool = false) {
        let typed = reset ? nil : PriceInput.tenge(amountDraft)
        guard reset || typed != nil else { return }
        let amount = typed == booking.calculatedPrice ? nil : typed
        guard amount != booking.finalAmount else { stopEditingAmount(); return }
        Task {
            if await bookingsStore.saveBookingAmount(id: booking.id, amount: amount) {
                stopEditingAmount()
                SuccessBanner.show(L("banner.amountSaved"))
            } else {
                saveFailed = true
            }
        }
    }

    private var divider: some View { Rectangle().fill(Self.divider).frame(height: 1) }

    private func detailRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundColor(Self.label)
            Spacer(minLength: 0)
            value().fontWeight(.semibold).foregroundColor(AppColor.ink)
        }
        .font(.system(size: 13.5))
        .padding(.vertical, 11)
    }

    @ViewBuilder private func actions(_ booking: Booking, status: AppointmentStatus) -> some View {
        switch status {
        case .pending, .upcoming:
            if confirming {
                confirmation(L("appointment.cancelConfirm"), yes: L("appointment.cancelYes")) {
                    await bookingsStore.cancelSavedAppointment(id: booking.id) // Shows its own banner.
                }
            } else {
                VStack(spacing: 8) {
                    // A manual reminder, for free and Premium masters alike.
                    if status == .upcoming, booking.start > Date(),
                       let url = ClientReminder.whatsappURL(phone: booking.clientPhone, message: reminderMessage(booking)) {
                        actionButton(L("appointment.remindWhatsApp"), icon: "WhatsAppRemindIcon", foreground: AppColor.brandTintText, background: AppColor.brandTint) { openURL(url) }
                            .accessibilityIdentifier("appointment-remind-whatsapp")
                    }
                    actionButton(L("appointment.cancel"), foreground: Self.warningText, background: Self.warningTint) { confirming = true }
                }
            }
        case .done:
            if confirming {
                confirmation(L("appointment.noShowConfirm"), yes: L("history.noShowYes")) {
                    let saved = await bookingsStore.setNoShow(id: booking.id, true)
                    if saved { SuccessBanner.show(L("banner.noShowMarked")) }
                    return saved
                }
            } else {
                VStack(spacing: 8) {
                    hint(L("appointment.noShowHint"))
                    actionButton(L("history.markNoShow"), foreground: Self.warningText, background: Self.warningTint) { confirming = true }
                }
            }
        case .cancelled where booking.start > Date():
            actionButton(L("appointment.restore"), foreground: AppColor.brandTintText, background: AppColor.brandTint) {
                run {
                    let saved = await bookingsStore.restoreAppointment(id: booking.id)
                    if saved { SuccessBanner.show(L("banner.appointmentRestored")) }
                    return saved
                }
            }
        case .noShow:
            actionButton(L("appointment.restoreDone"), foreground: AppColor.brandTintText, background: AppColor.brandTint) {
                run {
                    let saved = await bookingsStore.setNoShow(id: booking.id, false)
                    if saved { SuccessBanner.show(L("banner.statusChanged")) }
                    return saved
                }
            }
        case .cancelled:
            EmptyView()
        }
    }

    private func reminderMessage(_ booking: Booking) -> String {
        // The master's time zone, like the time: the phone's own could fall on another day.
        let day = booking.start.formatted(BookingCalendar.formatStyle.locale(locale).weekday(.wide).day().month(.wide))
        return ClientReminder.message(clientName: booking.clientName, day: day, time: BookingCalendar.time(booking.start),
                                      services: booking.serviceNames, address: booking.workplace?.label)
    }

    private func confirmation(_ text: String, yes: String, action: @escaping () async -> Bool) -> some View {
        VStack(spacing: 8) {
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(Self.label)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                actionButton(L("appointment.back"), foreground: Self.label, background: AppColor.screenBackground) { confirming = false }
                actionButton(yes, foreground: .white, background: Self.warningFill) { run(action) }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(AppColor.textMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    /// A full-width sheet button; `icon` is an asset drawn in the text colour before the title.
    private func actionButton(_ title: String, icon: String? = nil, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let icon { Image(icon).renderingMode(.template).resizable().frame(width: 18, height: 18) }
                Text(title)
            }
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(background))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(session.isBusy)
    }

    /// Runs a save; success closes the sheet, failure shows the error.
    private func run(_ action: @escaping () async -> Bool) {
        Task {
            if await action() { confirming = false; dismiss() } else { saveFailed = true }
        }
    }
}

/// The WhatsApp reminder a master sends by hand from an upcoming booking.
enum ClientReminder {
    /// The greeting uses the client's first name; the address goes on its own line when the booking has one.
    static func message(clientName: String, day: String, time: String, services: String, address: String?) -> String {
        let name = clientName.split(separator: " ").first.map(String.init) ?? clientName
        var text = String(format: L("appointment.reminderMessage"), name, day, time, services)
        if let address, !address.isEmpty { text += "\n" + String(format: L("appointment.reminderAddress"), address) }
        return text
    }

    /// A wa.me link with the text filled in; nil without a phone number.
    static func whatsappURL(phone: String, message: String) -> URL? {
        let digits = Client.phoneDigits(phone)
        guard !digits.isEmpty else { return nil }
        return URL(string: "https://wa.me/\(digits)?text=\(SupportViewModel.queryValue(message))")
    }
}

/// Text cut to a number of lines with "Ещё" that reveals the rest.
struct ExpandableText: View {
    let text: String
    let lines: Int
    @Binding var expanded: Bool
    var size: CGFloat = 14
    @State private var truncated = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(text)
                .font(.system(size: size))
                .lineSpacing(size * 0.4)
                .foregroundColor(AppColor.ink)
                .lineLimit(expanded ? nil : lines)
                .fixedSize(horizontal: false, vertical: true)
                .background(GeometryReader { shown in
                    // Measure the full text to know whether the limit cuts it.
                    Text(text).font(.system(size: size)).lineSpacing(size * 0.4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: shown.size.width, alignment: .leading)
                        .background(GeometryReader { full in
                            Color.clear.onAppear { truncated = full.size.height > shown.size.height + 1 }
                                .onChange(of: text) { _ in truncated = full.size.height > shown.size.height + 1 }
                        })
                        .hidden()
                })
            if truncated && !expanded {
                Button(L("clientCard.more")) { withAnimation(.easeInOut(duration: 0.2)) { expanded = true } }
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(AppColor.brand)
                    .buttonStyle(.plain)
            }
        }
    }
}

/// The note field. A chip's text goes in at the cursor (iOS 18+; before that, at the end):
/// on a new line unless the cursor already starts one, followed by a space.
private struct NoteTextEditor: View {
    @Binding var text: String
    @Binding var insert: String?
    var focus: FocusState<Bool>.Binding

    var body: some View {
        if #available(iOS 18.0, *) {
            SelectionNoteEditor(text: $text, insert: $insert, focus: focus)
        } else {
            TextEditor(text: $text)
                .focused(focus)
                .onChange(of: insert) { value in
                    guard let value else { return }
                    insert = nil
                    text = NoteTextEditor.inserting(value, into: text, at: text.endIndex).text
                    NoteTextEditor.refocus(focus)
                }
        }
    }

    /// A tapped chip takes the text view's focus; hand it back so typing continues.
    static func refocus(_ focus: FocusState<Bool>.Binding) {
        focus.wrappedValue = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focus.wrappedValue = true }
    }

    static func inserting(_ prefix: String, into text: String, at index: String.Index) -> (text: String, end: String.Index) {
        var chunk = prefix + " "
        if index > text.startIndex && text[text.index(before: index)] != "\n" { chunk = "\n" + chunk }
        var result = text
        let offset = text.distance(from: text.startIndex, to: index) + chunk.count
        result.insert(contentsOf: chunk, at: index)
        return (result, result.index(result.startIndex, offsetBy: offset))
    }
}

@available(iOS 18.0, *)
private struct SelectionNoteEditor: View {
    @Binding var text: String
    @Binding var insert: String?
    var focus: FocusState<Bool>.Binding
    @State private var selection: TextSelection?

    var body: some View {
        TextEditor(text: $text, selection: $selection)
            .focused(focus)
            // Opening the editor puts the cursor after the existing text.
            .onAppear { selection = TextSelection(insertionPoint: text.endIndex) }
            .onChange(of: insert) { _, value in
                guard let value else { return }
                insert = nil
                var index = text.endIndex
                if case .selection(let range) = selection?.indices, range.upperBound <= text.endIndex { index = range.upperBound }
                let result = NoteTextEditor.inserting(value, into: text, at: index)
                text = result.text
                selection = TextSelection(insertionPoint: result.end)
                NoteTextEditor.refocus(focus)
            }
    }
}
