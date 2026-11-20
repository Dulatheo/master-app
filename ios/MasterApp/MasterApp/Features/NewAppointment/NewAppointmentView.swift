import SwiftUI

/// Draft values are sent for saving only when Create is confirmed.
struct NewAppointmentView: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var profile: ProfileStore
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var model: NewAppointmentViewModel
    @EnvironmentObject private var subscription: SubscriptionStore
    @State private var isPaywallPresented = false
    @State private var isDiscountPaywallPresented = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var isEditing: Bool

    let initialClient: Client?
    let initialDate: Date
    let initialStart: Date?
    @State private var selectedClient: Client?
    @State private var services: [BookingService] = []
    @State private var selectedDate: Date
    @State private var selectedStart: Date?
    @State private var note = ""
    // Off by default: the master turns the WhatsApp reminder on per visit.
    @State private var remindClient = false
    /// The reminder time picked for this booking; nil: the master's default, as shown.
    @State private var reminderLead: ReminderLead?
    /// "Перерыв после услуги": minutes kept free after the visit.
    @State private var bufferMinutes = 0
    /// The client's discount by default; the master can change it for this visit only.
    @State private var discount: BookingDiscountChoice?
    @State private var discountTouched = false
    @State private var editingDiscount = false
    @State private var activeSheet: SheetKind?
    @State private var confirmDiscard = false
    @State private var errorMessage: String?
    @State private var isAddingService = false
    @State private var servicesBeforeAdd: [MockService] = []
    @State private var isCreating = false
    @State private var slotsLoading = false

    private enum SheetKind: Identifiable {
        case client, services, date
        var id: Self { self }
    }

    init(client: Client? = nil, date: Date = Date(), start: Date? = nil, services: [BookingService] = []) {
        initialClient = client
        _services = State(initialValue: services)
        initialDate = BookingCalendar.calendar.startOfDay(for: start ?? date)
        initialStart = start
        _selectedClient = State(initialValue: client)

        _selectedDate = State(initialValue: BookingCalendar.calendar.startOfDay(for: start ?? date))
        _selectedStart = State(initialValue: start)
    }

    private var totalMinutes: Int { services.reduce(0) { $0 + $1.minutes } }
    private var fullPrice: Int { services.reduce(0) { $0 + $1.price } }
    private var discountAmount: Int { discount?.discount.amount(of: fullPrice) ?? 0 }
    private var datePromotions: [Promotion] { model.promotions(on: selectedDate) }
    /// Until the master picks one, the best of the client's discount and the promotions on the visit date. Both are
    /// Premium: without it the visit has no discount unless the master gives a one-off one.
    private var autoDiscount: BookingDiscountChoice? {
        if subscription.isLocked { return nil }
        return BookingDiscountChoice.best(personal: selectedClient?.discount, promotions: datePromotions, total: fullPrice)
    }
    private func refreshDiscount() {
        // A plan that ran out takes back a client's discount or a promotion the master picked.
        if discountTouched, subscription.isLocked, let discount {
            if case .custom = discount {} else { discountTouched = false }
        }
        // A promotion the master picked stops being valid when the date leaves its period: go back to the best one.
        if discountTouched, case .promotion(let promotion) = discount, !datePromotions.contains(where: { $0.id == promotion.id }) {
            discountTouched = false
        }
        if !discountTouched { discount = autoDiscount }
    }
    private var totalPrice: Int { fullPrice - discountAmount }
    private var availableStarts: [Date] {
        model.availableStarts(on: selectedDate, minutes: totalMinutes, buffer: bufferMinutes)
    }
    private var isDirty: Bool {
        selectedClient != initialClient || selectedDate != initialDate || !services.isEmpty
            || selectedStart != initialStart || !note.isEmpty || remindClient || reminderLead != nil || bufferMinutes != 0 || discountTouched
    }
    private var validationMessage: String? {
        // A successful save occupies this slot before the sheet finishes dismissing.
        guard !isCreating else { return nil }
        if selectedClient == nil { return Strings.NewAppointment.validationChooseClient }
        if services.isEmpty { return Strings.NewAppointment.validationChooseService }
        if services.contains(where: { $0.price < 0 || $0.price > 10_000_000 || $0.minutes <= 0 }) {
            return Strings.NewAppointment.validationCheckPriceAndDuration
        }
        if selectedStart == nil { return Strings.NewAppointment.validationChooseTime }
        if model.isRemote && slotsLoading { return nil }
        if let conflict = selectedStart, !availableStarts.contains(conflict) {
            return Strings.NewAppointment.validationTimeUnavailable(date: BookingCalendar.display(conflict, date: .abbreviated, time: .shortened))
        }
        return nil
    }

    private var appointmentAddress: String {
        let draft = profile.draft
        if let start = selectedStart { return draft.workplace(at: start, minutes: totalMinutes)?.label ?? L("places.noInterval") }
        let intervals = draft.intervals(on: selectedDate)
        let places = intervals.compactMap { interval in draft.workplaces?.first { $0.id == interval.workplaceId } }
        if Set(places.map(\.id)).count == 1 { return places.first!.label }
        if intervals.isEmpty { return draft.workIntervals == nil && !draft.address.isEmpty ? draft.address : L("places.noInterval") }
        return intervals.compactMap { interval -> String? in
            guard let place = draft.workplaces?.first(where: { $0.id == interval.workplaceId }) else { return nil }
            return String(format: "%02d:%02d–%02d:%02d · %@", interval.start / 60, interval.start % 60, interval.end / 60, interval.end % 60, place.label)
        }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    clientSection
                    servicesSection
                    if !services.isEmpty { priceSection }
                    bufferSection
                    dateSection
                    (Text(L("newAppointment.addressLabel") + " ").fontWeight(.semibold).foregroundColor(AppColor.ink)
                        + Text(appointmentAddress).foregroundColor(AppColor.textSecondary))
                        .font(AppFont.body)
                    timeSection
                    reminderSection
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
        .task(id: "\(BackendDate.day(selectedDate))|\(totalMinutes)|\(bufferMinutes)") {
            guard model.isRemote, (5...720).contains(totalMinutes) else { return }
            slotsLoading = true
            await model.loadAvailability(on: selectedDate, minutes: totalMinutes, buffer: bufferMinutes)
            guard !Task.isCancelled else { return }
            slotsLoading = false
            revalidateTime()
        }
        .preferredColorScheme(.light)
        .interactiveDismissDisabled(isDirty || isCreating)
        .disabled(isCreating)
        .alert(Strings.NewAppointment.discardTitle, isPresented: $confirmDiscard) {
            Button(Strings.NewAppointment.discardChanges, role: .destructive) { dismiss() }
            Button(Strings.NewAppointment.keepEditing, role: .cancel) {}
        }
        .alert(Strings.NewAppointment.errorAlertTitle, isPresented: Binding(
            get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } }
        )) {
            Button(Strings.NewAppointment.ok, role: .cancel) { errorMessage = nil }
        } message: { Text(errorMessage ?? "") }
        .sheet(item: $activeSheet) { sheet in
            if sheet == .date {
                AppCalendarSheet(selectedDate: selectedDate, minimumDate: Date()) { date in
                    selectedDate = date
                }
            } else {
                NavigationStack {
                    Group {
                        if sheet == .client {
                            ClientPickerView(selectedID: selectedClient?.id) { client in
                                selectedClient = client
                                activeSheet = nil
                            }
                        } else {
                            servicePicker
                        }
                    }
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbarColorScheme(.light, for: .navigationBar)
                    .toolbar {
                        if sheet != .client {
                            ToolbarItem(placement: .cancellationAction) {
                                Button(Strings.Registration.cancel) { activeSheet = nil }
                            }
                        }
                        ToolbarItem(placement: .confirmationAction) {
                            if sheet == .client {
                                Button(Strings.NewAppointment.done) { activeSheet = nil }
                            } else {
                                Button {
                                    servicesBeforeAdd = model.profileServices
                                    isAddingService = true
                                } label: { Image(systemName: "plus") }
                                .accessibilityLabel(Strings.Registration.addService)
                                .disabled(session.isBusy)
                            }
                        }
                    }
                }
                .tint(AppColor.brand)
                .preferredColorScheme(.light)
                .presentationDetents([.large])
            }
        }
        .onChange(of: selectedDate) { _ in selectedStart = nil }
        .onChange(of: services) { _ in revalidateTime() }
        .onChange(of: bufferMinutes) { _ in revalidateTime() }
        // The client, services and date decide the best discount, unless the master already chose one for this visit.
        .onChange(of: selectedClient) { _ in refreshDiscount() }
        .onChange(of: services) { _ in refreshDiscount() }
        .onChange(of: selectedDate) { _ in refreshDiscount() }
        .onChange(of: model.allPromotions) { _ in refreshDiscount() }
        .onChange(of: subscription.isLocked) { locked in
            refreshDiscount()
            if locked { remindClient = false }
        }
        .onAppear { refreshDiscount() }
        .task { await model.loadPromotions() }
        .sheet(isPresented: $editingDiscount) {
            VisitDiscountSheet(personal: selectedClient?.discount, promotions: datePromotions, total: fullPrice, current: discount,
                               locked: subscription.isLocked, onLocked: { isDiscountPaywallPresented = true }) { choice in
                discount = choice
                discountTouched = true
            }
            // Over the discount sheet, which a cover from the form cannot open over.
            // "View subscription" only closes it: the booking being filled in stays.
            .premiumPaywall(isPresented: $isDiscountPaywallPresented, store: subscription, onShowSubscription: nil)
        }
        .premiumPaywall(isPresented: $isPaywallPresented, store: subscription, onShowSubscription: nil)
        .onChange(of: scenePhase) { phase in
            if phase == .active { revalidateTime() }
        }
    }

    /// Section headings of the form: larger and dark, unlike the in-card field labels.
    private func sectionTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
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
            sectionTitle(Strings.NewAppointment.servicesSectionLabel)
            ForEach($services) { $service in
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(service.name).font(AppFont.rowTitle).foregroundColor(AppColor.ink)
                                Text("\(Strings.Common.minutesShort(service.minutes)) · \(BookingCalendar.money(service.price))")
                                    .font(.subheadline).foregroundColor(AppColor.textSecondary)
                            }
                            Spacer()
                            Button {
                                services.removeAll { $0.id == service.id }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(AppColor.textMuted).frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                            .accessibilityLabel(Strings.NewAppointment.removeService(name: service.name))
                        }
                        DisclosureGroup(Strings.NewAppointment.adjustPriceAndDuration) {
                            VStack(spacing: 14) {
                                Stepper(Strings.Common.minutesShort(service.minutes), value: $service.minutes, in: 5...720, step: 5)
                                HStack {
                                    Text(Strings.NewAppointment.priceFieldLabel)
                                    Spacer()
                                    TextField(Strings.NewAppointment.pricePlaceholder, value: Binding(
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
                Label(services.isEmpty ? Strings.NewAppointment.chooseServicesLabel : Strings.NewAppointment.addServiceLabel, systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16).background(Color.white).clipShape(RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    private var dateSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionTitle(Strings.NewAppointment.date)
            Button { activeSheet = .date } label: {
                HStack {
                    Text(selectedDate.formatted(BookingCalendar.formatStyle.weekday(.wide).day().month(.wide).year()))
                        .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.ink)
                    Spacer()
                    Image(systemName: "calendar")
                }
            }
            ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(dateStripDates, id: \.self) { date in
                    let isSelected = BookingCalendar.calendar.isDate(date, inSameDayAs: selectedDate)
                    let isPast = date < BookingCalendar.calendar.startOfDay(for: Date())
                    Button { selectedDate = date } label: {
                        VStack(spacing: 6) {
                            Text(date.formatted(BookingCalendar.formatStyle.weekday(.abbreviated)))
                                .font(.caption2)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                            Text(date.formatted(BookingCalendar.formatStyle.day())).font(.headline)
                        }
                        .frame(width: 46, height: 62)
                        .foregroundColor(isSelected ? .white : AppColor.ink)
                        .background(isSelected ? AppColor.brand : .white)
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                        .opacity(isPast ? 0.35 : 1)
                    }
                    .disabled(isPast)
                    .id(BookingCalendar.calendar.startOfDay(for: date))
                    .accessibilityLabel(BookingCalendar.display(date, date: .complete, time: .omitted))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
            }
            .onAppear { proxy.scrollTo(BookingCalendar.calendar.startOfDay(for: selectedDate), anchor: .center) }
            .onChange(of: selectedDate) { date in
                withAnimation { proxy.scrollTo(BookingCalendar.calendar.startOfDay(for: date), anchor: .center) }
            }
            }
        }
    }

    /// From this week's Monday through 13 weeks ahead, and always far enough to include the selected day.
    private var dateStripDates: [Date] {
        var calendar = BookingCalendar.calendar
        calendar.firstWeekday = 2
        let today = calendar.startOfDay(for: Date())
        let first = calendar.dateInterval(of: .weekOfYear, for: min(today, selectedDate))?.start ?? today
        let last = max(calendar.date(byAdding: .day, value: 13 * 7, to: first) ?? today, selectedDate)
        let count = (calendar.dateComponents([.day], from: first, to: last).day ?? 0) + 7
        return (0..<count).compactMap { calendar.date(byAdding: .day, value: $0, to: first) }
    }

    private func discountTitle(_ choice: BookingDiscountChoice) -> String {
        switch choice {
        case .personal: return L("discount.title")
        case .promotion(let promotion): return String(format: L("promotions.label"), promotion.name)
        case .custom: return L("discount.custom")
        }
    }

    /// "Выбрана самая выгодная · персональная −10% не применяется" when the client's own lost to a promotion.
    private func discountHint(_ choice: BookingDiscountChoice) -> String {
        if case .promotion = choice, !discountTouched, let personal = selectedClient?.discount, personal.amount(of: fullPrice) > 0 {
            return String(format: L("promotions.bestHint"), personal.badge)
        }
        return L("discount.changeHint")
    }

    /// "Услуги 15 000 ₸" and the discount for this visit, with "Изменить" / "Добавить".
    private var priceSection: some View {
        VStack(spacing: 0) {
            HStack {
                Text(Strings.NewAppointment.servicesSectionLabel).font(.system(size: 14)).foregroundColor(AppColor.textSecondary)
                Spacer()
                Text(BookingCalendar.money(fullPrice)).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundColor(AppColor.ink)
            }
            .padding(.vertical, 12)
            Rectangle().fill(Color(hex: 0xEEF2F0)).frame(height: 1)
            if let discount, discountAmount > 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        DiscountBadge(text: discount.discount.badge)
                        Text(discountTitle(discount))
                            .font(.system(size: 14, weight: .medium)).foregroundColor(AppColor.ink).lineLimit(1)
                        Spacer(minLength: 8)
                        Text("−" + BookingCalendar.money(discountAmount))
                            .font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundColor(DiscountStyle.text)
                    }
                    HStack(alignment: .firstTextBaseline) {
                        Text(discountHint(discount)).font(.system(size: 12)).foregroundColor(Color(hex: 0x9AA2AA))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(L("discount.change")) { editingDiscount = true }
                            .font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.brand)
                            .accessibilityIdentifier("booking-discount-change")
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 13)
            } else {
                HStack {
                    Text(L("discount.label")).font(.system(size: 14)).foregroundColor(AppColor.textSecondary)
                    Text(L("discount.none")).font(.system(size: 14, weight: .medium)).foregroundColor(Color(hex: 0x9AA2AA))
                    Spacer()
                    Button(L("discount.add")) { editingDiscount = true }
                        .font(.system(size: 13, weight: .semibold)).foregroundColor(AppColor.brand)
                        .accessibilityIdentifier("booking-discount-add")
                }
                .padding(.vertical, 12)
            }
        }
        .padding(.horizontal, 18)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
    }

    private static let bufferOptions = [0, 10, 15, 30, 45]

    private var bufferSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle(L("newAppointment.bufferTitle"))
            Card {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 6) {
                            ForEach(Self.bufferOptions, id: \.self) { minutes in
                                let selected = bufferMinutes == minutes
                                Button { bufferMinutes = minutes } label: {
                                    Text(minutes == 0 ? L("newAppointment.bufferNone") : Strings.Common.minutesShort(minutes))
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                        .foregroundColor(selected ? .white : AppColor.ink)
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 9)
                                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(selected ? AppColor.ink : AppColor.screenBackground))
                                }
                                .buttonStyle(.plain)
                                .accessibilityAddTraits(selected ? .isSelected : [])
                            }
                    }
                    Text(L("newAppointment.bufferHint"))
                        .font(.caption)
                        .foregroundColor(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var timeSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle(Strings.NewAppointment.time)
                Spacer()
                if totalMinutes > 0 {
                    Text(Strings.Common.minutesShort(totalMinutes)).font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }
            if services.isEmpty {
                // Same dashed empty state as an empty service list.
                Text(Strings.NewAppointment.chooseServicesHint)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .padding(.horizontal, 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                            .foregroundColor(AppColor.dashedBorder)
                    )
            } else if slotsLoading {
                ProgressView().tint(AppColor.brand)
            } else if availableStarts.isEmpty {
                Card {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(Strings.NewAppointment.noAvailableTimesTitle).font(.subheadline.weight(.semibold))
                        Button(Strings.NewAppointment.findNextAvailableDay) { findNextDay() }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                ForEach(0..<3, id: \.self) { period in timeGroup(period) }
            }
            if let selectedStart {
                Label(timeRange(selectedStart), systemImage: "clock")
                    .font(.subheadline.weight(.semibold)).foregroundColor(AppColor.brand)
                if !isCreating && totalMinutes > 0 && !availableStarts.contains(selectedStart) {
                    Text(Strings.Schedule.timeUnavailableAlertTitle)
                        .font(.caption).foregroundColor(.red)
                }
            }
        }
    }

    @ViewBuilder
    private func timeGroup(_ period: Int) -> some View {
        let slots = availableStarts.filter {
            let hour = BookingCalendar.calendar.component(.hour, from: $0)
            return period == 0 ? hour < 12 : (period == 1 ? hour >= 12 && hour < 17 : hour >= 17)
        }
        if !slots.isEmpty {
            Text([Strings.NewAppointment.periodMorning, Strings.NewAppointment.periodAfternoon, Strings.NewAppointment.periodEvening][period])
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

    /// The reminder switch for the tap and for VoiceOver alike: off without Premium, where turning it on opens the paywall.
    private var reminder: Binding<Bool> {
        Binding(get: { remindClient && !subscription.isLocked },
                set: { on in if subscription.isLocked { isPaywallPresented = true } else { remindClient = on } })
    }

    /// The reminder switch and, while it is on, when the reminder goes out: one card.
    private var reminderSection: some View {
        Card {
            VStack(alignment: .leading, spacing: Spacing.md) {
                reminderToggle
                if remindClient && !subscription.isLocked {
                    CardRowDivider()
                    ReminderLeadChoice(store: dependencies.reminderSettings, choice: $reminderLead)
                }
            }
        }
    }

    /// The whole row toggles: a bare Toggle in this scrolling sheet only reacted to drags, not taps. Reminders are
    /// Premium: without it the row stays off and opens the paywall.
    private var reminderToggle: some View {
        Button {
            if subscription.isLocked { isPaywallPresented = true } else { remindClient.toggle() }
        } label: {
            Toggle(isOn: reminder) {
                HStack(spacing: 8) {
                    Text(Strings.NewAppointment.remindClient)
                    if subscription.isLocked { PremiumBadge() }
                }
            }
            .font(.subheadline)
            .foregroundColor(AppColor.ink)
            .allowsHitTesting(false)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(subscription.isLocked ? Strings.NewAppointment.remindClient + ", " + Strings.Subscription.premiumBadge : Strings.NewAppointment.remindClient,
                   isOn: reminder)
        }
    }

    private var detailsSection: some View {
        Card {
            VStack(alignment: .leading, spacing: 10) {
                Text(Strings.NewAppointment.additionalInfoLabel).font(.subheadline.weight(.semibold))
                TextField(Strings.NewAppointment.notePlaceholder, text: $note, axis: .vertical)
                    .focused($isEditing)
                    .lineLimit(3...6).font(.subheadline)
            }
        }
    }

    private var bookingFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedStart.map(timeRange) ?? "\(totalMinutes) min")
                        .font(.subheadline.weight(.semibold))
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 1) {
                    if discountAmount > 0 {
                        Text(BookingCalendar.money(fullPrice)).font(.system(size: 13)).strikethrough().foregroundColor(AppColor.textMuted)
                    }
                    Text(BookingCalendar.money(totalPrice)).font(.title3.weight(.bold))
                }
            }
            if let message = validationMessage {
                Text(message).font(.caption).foregroundColor(AppColor.textSecondary)
            }
            PrimaryButton(title: Strings.NewAppointment.create,
                          style: validationMessage == nil && !slotsLoading && !isCreating ? .dark : .disabled) { create() }
        }
        .padding(.horizontal, Spacing.lg).padding(.vertical, 12)
        .foregroundColor(AppColor.ink)
        .background(Color.white)
    }

    private var servicePicker: some View {
        Group {
            if model.catalog.isEmpty {
                // Same empty state as "My services" in More.
                ScrollView {
                    VStack(spacing: 5) {
                        Text(Strings.Registration.noServicesTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(AppColor.textSecondary)
                        Text(Strings.Registration.noServicesSubtitle)
                            .font(.system(size: 12.5))
                            .foregroundColor(AppColor.textMuted)
                            .multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 26)
                    .padding(.horizontal, 20)
                    .overlay(
                        RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5]))
                            .foregroundColor(AppColor.dashedBorder)
                    )
                    .padding(Spacing.lg)
                }
            } else {
                List(model.catalog) { service in
                    let isSelected = services.contains { $0.id == service.id }
                    Button { selectService(service) } label: {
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
            }
        }
        .background(AppColor.screenBackground)
        // Same editor as "My services" in More; the new service is saved and selected.
        .sheet(isPresented: $isAddingService, onDismiss: saveAddedService) {
            AddServiceView().appEnvironment(dependencies).appSheetStyle(showDragIndicator: false)
        }
        .navigationTitle(Strings.NewAppointment.chooseServicesTitle)
    }

    private func selectService(_ service: MockService) {
        if !services.contains(where: { $0.id == service.id }) {
            services.append(BookingService(id: service.id, name: service.name,
                                           minutes: max(5, BookingCalendar.durationMinutes(service.duration)),
                                           price: Int(service.price.filter(\.isNumber)) ?? 0, color: service.resolvedColor))
        }
        activeSheet = nil
    }

    /// `AddServiceView` appends to the profile draft; persist it like More does.
    private func saveAddedService() {
        let before = servicesBeforeAdd
        Task {
            switch await model.saveAddedService(before: before) {
            case .unchanged:
                break
            case .saved(let selectable):
                SuccessBanner.show(L("banner.serviceAdded"))
                if let saved = selectable, !services.contains(where: { $0.id == saved.id }) {
                    selectService(saved)
                }
            case .failed:
                errorMessage = session.lastError ?? L("backend.requestFailed")
            }
        }
    }

    private func timeRange(_ start: Date) -> String {
        guard totalMinutes > 0 else { return BookingCalendar.time(start) }
        let end = start.addingTimeInterval(Double(totalMinutes * 60))
        return "\(BookingCalendar.time(start))–\(BookingCalendar.time(end))"
    }

    private func revalidateTime() {
        guard !isCreating else { return }
        // A timeline selection is intentional. Preserve it and show validation
        // if the chosen services no longer fit, rather than replacing the time.
        if selectedStart == initialStart { return }
        if let selectedStart, !availableStarts.contains(selectedStart) { self.selectedStart = nil }
    }

    private func findNextDay() {
        Task {
            if let day = await model.nextDayWithSlots(after: selectedDate, minutes: totalMinutes, buffer: bufferMinutes) {
                selectedDate = day
            } else {
                errorMessage = Strings.NewAppointment.findNextAvailableDayNoResult
            }
        }
    }

    private func create() {
        guard !isCreating, !slotsLoading, validationMessage == nil, let selectedClient, let selectedStart else { return }
        isCreating = true
        Task {
            if await model.create(client: selectedClient, services: services, start: selectedStart,
                                  note: note, remindClient: remindClient && !subscription.isLocked, bufferMinutes: bufferMinutes,
                                  discount: discountAmount > 0 ? discount : nil,
                                  // The time the sheet shows, so what the master saw is what is saved. Before the
                                  // master's default has loaded none is sent: the server applies the real default.
                                  reminderLead: reminderLead ?? (dependencies.reminderSettings.isLoaded ? dependencies.reminderSettings.lead : nil)) {
                // Keep validation suspended throughout the dismissal animation.
                dismiss()
            } else {
                isCreating = false
                revalidateTime()
                errorMessage = session.lastError ?? Strings.NewAppointment.timeUnavailableMessage
            }
        }
    }
}

#Preview {
    NewAppointmentView().appEnvironment(AppDependencies())
}
