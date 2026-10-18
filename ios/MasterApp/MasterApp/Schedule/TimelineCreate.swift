import SwiftUI

// Quick create on the calendar timeline (design "Schedule Calendar"): a bottom
// sheet over a dimmed screen, with a dashed "ghost" of the future block on the
// timeline. Creates a booking (client + service) or a break.

struct TimelineDraft: Equatable {
    enum Section { case time, services }

    var day: Date          // start of day; fixed while the sheet is open
    var start: Int         // minute of day
    var minutes: Int
    var client: Client?
    var serviceID: UUID?
    var open: Section?
    var isSaving = false

    var end: Int { start + minutes }
}

extension AppState {
    /// Gaps between the day's work intervals, or the classic lunch break.
    func regularBreaks(on date: Date) -> [Range<Int>] {
        let draft = registrationDraft
        if draft.workIntervals != nil {
            let intervals = draft.intervals(on: date)
            return zip(intervals, intervals.dropFirst()).compactMap { $0.end < $1.start ? $0.end..<$1.start : nil }
        }
        let hours = bookingHours
        return hours.breakEnd > hours.breakStart ? [hours.breakStart..<hours.breakEnd] : []
    }

    /// Bookings and breaks overlapping start..<end, as "Асем Есилбаева 10:00–11:45" / "перерыв 14:00–15:00".
    func timelineConflicts(on day: Date, start: Int, end: Int) -> [String] {
        func label(_ s: Int, _ e: Int) -> String { "\(TimelineFormat.time(s))–\(TimelineFormat.time(e))" }
        var result: [String] = []
        for entry in scheduleEntries(on: day) {
            let parts = entry.time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { continue }
            let s = parts[0] * 60 + parts[1], e = s + entry.durationMinutes
            guard s < end && e > start else { continue }
            result.append(entry.isBreak ? "\(L("timeline.conflictBreak")) \(label(s, e))" : "\(entry.title) \(label(s, e))")
        }
        for gap in regularBreaks(on: day) where gap.lowerBound < end && gap.upperBound > start {
            result.append("\(L("timeline.conflictBreak")) \(label(gap.lowerBound, gap.upperBound))")
        }
        return result
    }

    /// Minutes before now (today) can't be booked.
    func timelineIsPast(_ day: Date, minute: Int) -> Bool {
        guard let date = BookingCalendar.date(on: day, minute: minute) else { return true }
        return date < Date()
    }

    func openTimelineDraft(day: Date, start: Int) {
        let day = BookingCalendar.calendar.startOfDay(for: day)
        let last = timelineRange(on: day)?.upperBound ?? start + 60
        timelineDraft = TimelineDraft(day: day, start: start, minutes: max(15, min(60, last - start)))
    }

    /// "+": the first free hour from 12:00 (not in the past), else the first free slot of the day.
    func firstFreeTimelineStart(on day: Date) -> Int? {
        guard let range = timelineRange(on: day) else { return nil }
        let candidates = Array(stride(from: max(720, range.lowerBound), to: range.upperBound, by: 15))
            + Array(stride(from: range.lowerBound, to: min(720, range.upperBound), by: 15))
        let free = { (s: Int, length: Int) in
            s + length <= range.upperBound && !self.timelineIsPast(day, minute: s)
                && self.timelineConflicts(on: day, start: s, end: s + length).isEmpty
        }
        return candidates.first { free($0, 60) } ?? candidates.first { free($0, 15) }
    }

    /// Saves the draft as a booking or a break; on success closes the sheet,
    /// highlights the new block and shows the dark toast.
    func createFromTimeline(asBreak: Bool) async -> Bool {
        guard var draft = timelineDraft, let startDate = BookingCalendar.date(on: draft.day, minute: draft.start) else { return false }
        draft.isSaving = true
        timelineDraft = draft
        let range = "\(TimelineFormat.time(draft.start)) – \(TimelineFormat.time(draft.end))"
        let when = "\(TimelineFormat.shortDay(draft.day)), \(range)"
        if asBreak {
            guard await saveBreak(start: startDate, minutes: draft.minutes) else { timelineDraft?.isSaving = false; return false }
            let id = addedBreaks.first { $0.start == startDate }?.id
            finishTimelineCreate(highlight: id, title: L("banner.breakAdded"), subtitle: when)
            return true
        }
        guard let client = draft.client,
              let service = bookingServices.first(where: { $0.id == draft.serviceID }) else { timelineDraft?.isSaving = false; return false }
        let booking = BookingService(id: service.id, name: service.name, minutes: draft.minutes,
                                     price: Int(service.price.filter(\.isNumber)) ?? 0, color: service.resolvedColor)
        guard await saveBookings(client: client, services: [booking], starts: [startDate], note: "", remindClient: true) else {
            timelineDraft?.isSaving = false
            return false
        }
        createdAppointmentToReveal = nil
        appointmentNotice = nil // The dark toast below replaces the generic banner.
        let id = bookings.first { $0.start == startDate && $0.clientName == client.name }?.id
        finishTimelineCreate(highlight: id, title: L("banner.appointmentAdded"),
                             subtitle: "\(client.name) · \(service.name) · \(when)")
        return true
    }

    private func finishTimelineCreate(highlight id: UUID?, title: String, subtitle: String) {
        withAnimation(.spring(response: 0.38, dampingFraction: 0.9)) { timelineDraft = nil }
        SuccessBanner.show(title, subtitle: subtitle, dark: true)
        guard let id else { return }
        timelineHighlight = id
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard self?.timelineHighlight == id else { return }
            withAnimation(.easeOut(duration: 0.7)) { self?.timelineHighlight = nil }
        }
    }
}

enum TimelineFormat {
    static let durations = [15, 30, 45, 60, 90, 120, 180]

    static func time(_ minute: Int) -> String { String(format: "%02d:%02d", minute / 60, minute % 60) }

    /// "45 мин", "1 ч", "1 ч 30 мин".
    static func duration(_ minutes: Int) -> String {
        guard minutes >= 60 else { return Strings.Common.minutesShort(minutes) }
        let hours = String(format: L("common.durationHours"), minutes / 60)
        return minutes % 60 == 0 ? hours : "\(hours) \(Strings.Common.minutesShort(minutes % 60))"
    }

    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "чт, 16 октября".
    static func sheetDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EE, d MMMM"
        return formatter.string(from: date).replacingOccurrences(of: ".", with: "").lowercasedUnlessEnglish(locale)
    }

    /// "чт 16 окт".
    static func shortDay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "EE d MMM"
        return formatter.string(from: date).replacingOccurrences(of: ".", with: "").lowercasedUnlessEnglish(locale)
    }
}

/// Top-rounded sheet shape (iOS 16 has no UnevenRoundedRectangle).
private struct TopRounded: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight],
                          cornerRadii: CGSize(width: radius, height: radius)).cgPath)
    }
}

/// Dim + bottom sheet, attached once over the whole tab shell.
struct TimelineCreateOverlay: View {
    @EnvironmentObject private var appState: AppState

    var body: some View {
        ZStack(alignment: .bottom) {
            if appState.timelineDraft != nil {
                Color(hex: 0x14181C).opacity(0.38)
                    .ignoresSafeArea()
                    .onTapGesture { close() }
                    .transition(.opacity)
                TimelineCreateSheet(close: close)
                    .transition(.move(edge: .bottom))
            }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.86), value: appState.timelineDraft == nil)
    }

    private func close() {
        guard appState.timelineDraft?.isSaving != true else { return }
        appState.timelineDraft = nil
    }
}

private struct TimelineCreateSheet: View {
    @EnvironmentObject private var appState: AppState
    let close: () -> Void
    @State private var pickingClient = false
    @State private var failed = false

    private static let field = Color(hex: 0xF2F6F4)
    private static let label = Color(hex: 0x5B646D)
    private static let faint = Color(hex: 0x9AA2AA)
    private static let dashed = Color(hex: 0xC9D3CE)
    private static let mint = Color(hex: 0xEEF6F3)

    private var draft: TimelineDraft { appState.timelineDraft ?? TimelineDraft(day: Date(), start: 600, minutes: 60) }
    private func update(_ change: (inout TimelineDraft) -> Void) {
        guard var value = appState.timelineDraft else { return }
        change(&value)
        withAnimation(.easeInOut(duration: 0.25)) { appState.timelineDraft = value }
    }

    private var range: Range<Int> { appState.timelineRange(on: draft.day) ?? 540..<1260 }
    private var service: MockService? { appState.bookingServices.first { $0.id == draft.serviceID } }
    /// While saving, the new booking is already in the schedule (before the
    /// sheet closes) and would "overlap" itself, so conflicts are not shown then.
    private var conflicts: [String] {
        draft.isSaving ? [] : appState.timelineConflicts(on: draft.day, start: draft.start, end: draft.end)
    }
    private var canSave: Bool { conflicts.isEmpty && !draft.isSaving && !appState.timelineIsPast(draft.day, minute: draft.start) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(Color(hex: 0xDFE5E2)).frame(width: 38, height: 5)
                .frame(maxWidth: .infinity).padding(.bottom, 2)
            header
            timeCard
            if let client = draft.client { clientChosen(client) } else { clientEmpty }
            if draft.client != nil {
                if let service { serviceChosen(service) } else { serviceEmpty }
                if draft.open == .services { serviceList }
            }
            if !conflicts.isEmpty {
                Text(String(format: L("timeline.conflict"), conflicts.joined(separator: ", ")))
                    .font(.system(size: 12.5))
                    .foregroundColor(Color(hex: 0xB0532F))
                    .padding(.vertical, 9)
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(hex: 0xFBEAE3)))
                    .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(.top, 10)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(TopRounded(radius: 28).fill(Color.white).ignoresSafeArea(edges: .bottom)
            .shadow(color: AppColor.ink.opacity(0.12), radius: 20, y: -10))
        .sheet(isPresented: $pickingClient) {
            NavigationStack {
                ClientPickerView(selectedID: draft.client?.id) { client in
                    update {
                        if $0.client?.id != client.id { $0.serviceID = nil }
                        $0.client = client
                        $0.open = $0.serviceID == nil ? .services : $0.open
                    }
                    pickingClient = false
                }
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button(Strings.NewAppointment.done) { pickingClient = false } } }
            }
            .tint(AppColor.brand)
            .preferredColorScheme(.light)
        }
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 2) {
                Text(L(draft.client == nil ? "timeline.newTitle" : "timeline.newAppointmentTitle"))
                    .font(.system(size: 20, weight: .bold))
                    .tracking(-0.2)
                    .foregroundColor(AppColor.ink)
                Text(TimelineFormat.sheetDay(draft.day))
                    .font(.system(size: 13))
                    .foregroundColor(Self.faint)
            }
            Spacer(minLength: 8)
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(Self.label)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(Self.field))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Strings.Registration.cancel)
        }
    }

    // MARK: Time

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                update { $0.open = $0.open == .time ? nil : .time }
            } label: {
                HStack(spacing: 12) {
                    Text(L("timeline.time")).font(.system(size: 14)).foregroundColor(Self.label)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        Text("\(TimelineFormat.time(draft.start)) – \(TimelineFormat.time(draft.end)) · \(TimelineFormat.duration(draft.minutes))")
                            .font(.system(size: 14, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .rotationEffect(.degrees(draft.open == .time ? 180 : 0))
                    }
                    .foregroundColor(draft.open == .time ? AppColor.brand : AppColor.ink)
                }
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if draft.open == .time {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("timeline.start")).font(.system(size: 11.5)).foregroundColor(Self.faint)
                    startSlots
                    Text(L("timeline.duration")).font(.system(size: 11.5)).foregroundColor(Self.faint).padding(.top, 2)
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(TimelineFormat.durations, id: \.self) { minutes in
                            chip(TimelineFormat.duration(minutes), selected: minutes == draft.minutes, busy: false) {
                                update { $0.minutes = minutes }
                            }
                        }
                    }
                }
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 2)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Self.field))
    }

    private var startSlots: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(stride(from: range.lowerBound, to: range.upperBound, by: 15)), id: \.self) { minute in
                        let busy = minute != draft.start && (appState.timelineIsPast(draft.day, minute: minute)
                            || !appState.timelineConflicts(on: draft.day, start: minute, end: minute + 15).isEmpty)
                        chip(TimelineFormat.time(minute), selected: minute == draft.start, busy: busy) {
                            update { $0.start = minute; $0.minutes = min($0.minutes, max(15, range.upperBound - minute)) }
                        }
                        .id(minute)
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, -14)
            .onAppear { proxy.scrollTo(draft.start, anchor: .center) }
        }
    }

    private func chip(_ title: String, selected: Bool, busy: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .strikethrough(busy)
                .foregroundColor(selected ? .white : busy ? Color(hex: 0xB9C2C9) : AppColor.ink)
                .padding(.vertical, 7)
                .padding(.horizontal, 10)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? AppColor.brand : Color.white))
        }
        .buttonStyle(.plain)
    }

    // MARK: Client

    private var clientEmpty: some View {
        Button { pickingClient = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "person")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(AppColor.brand)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Self.mint))
                VStack(alignment: .leading, spacing: 1) {
                    Text(L("timeline.client")).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink)
                    Text(L("timeline.clientHint")).font(.system(size: 12.5)).foregroundColor(Self.faint)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundColor(Self.faint)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Self.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func clientChosen(_ client: Client) -> some View {
        HStack(spacing: 12) {
            Text(client.name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased())
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(AppColor.brand))
            Button { pickingClient = true } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(client.name).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                    Text(ContactPhoneFormat.format(client.phone)).font(.system(size: 12.5)).foregroundColor(Self.label).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            clearButton { update { $0.client = nil; $0.serviceID = nil; $0.open = nil } }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Self.mint))
    }

    private func clearButton(_ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(Self.label)
                .frame(width: 28, height: 28)
                .background(Circle().fill(Color.white))
        }
        .buttonStyle(.plain)
    }

    // MARK: Service

    private var serviceEmpty: some View {
        Button { update { $0.open = $0.open == .services ? nil : .services } } label: {
            HStack(spacing: 12) {
                Text(L("timeline.chooseService")).font(.system(size: 14)).foregroundColor(Self.faint)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(Self.faint)
                    .rotationEffect(.degrees(draft.open == .services ? 180 : 0))
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(draft.open == .services ? AppColor.brand : Self.dashed, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func serviceChosen(_ service: MockService) -> some View {
        let color = ServicePalette.display(service.resolvedColor)
        return HStack(spacing: 12) {
            Circle().fill(color).frame(width: 12, height: 12)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white))
            Button { update { $0.open = $0.open == .services ? nil : .services } } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(service.name).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                    Text(meta(service)).font(.system(size: 12.5)).foregroundColor(Self.label).lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            clearButton { update { $0.serviceID = nil; $0.open = .services } }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(color.opacity(0.14)))
    }

    private var serviceList: some View {
        ScrollView {
            VStack(spacing: 0) {
                ForEach(appState.bookingServices) { item in
                    Button {
                        let minutes = max(5, BookingCalendar.durationMinutes(item.duration))
                        update {
                            $0.serviceID = item.id
                            $0.minutes = max(15, min(minutes, range.upperBound - $0.start))
                            $0.open = nil
                        }
                    } label: {
                        HStack(spacing: 10) {
                            Circle().fill(ServicePalette.display(item.resolvedColor)).frame(width: 9, height: 9)
                            Text(item.name).font(.system(size: 14, weight: .semibold)).foregroundColor(AppColor.ink).lineLimit(1)
                            Spacer(minLength: 6)
                            Text(meta(item)).font(.system(size: 12.5)).foregroundColor(AppColor.textSecondary).lineLimit(1)
                        }
                        .padding(.vertical, 10)
                        .padding(.horizontal, 8)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(item.id == draft.serviceID ? Color.white : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 6)
        }
        .frame(maxHeight: 196)
        .fixedSize(horizontal: false, vertical: true)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Self.field))
        .padding(.top, -6)
    }

    private func meta(_ service: MockService) -> String {
        "\(TimelineFormat.duration(max(5, BookingCalendar.durationMinutes(service.duration)))) · \(service.price)"
    }

    // MARK: Buttons

    private var buttons: some View {
        HStack(spacing: 8) {
            if draft.client == nil {
                actionButton(L("timeline.addBreak"), foreground: AppColor.ink, background: Self.field, enabled: canSave) { save(asBreak: true) }
                    .opacity(canSave ? 1 : 0.45)
            }
            let ready = draft.client != nil && service != nil && canSave
            let title = draft.client == nil ? L("timeline.bookClient") : (service == nil ? L("timeline.chooseService") : L("timeline.create"))
            actionButton(title, foreground: ready ? .white : Color(hex: 0x5F9A85), background: ready ? AppColor.brand : Color(hex: 0xCFE9DE), enabled: ready) {
                save(asBreak: false)
            }
            .animation(.easeInOut(duration: 0.2), value: ready)
        }
    }

    private func actionButton(_ title: String, foreground: Color, background: Color, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(background))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func save(asBreak: Bool) {
        Task { if !(await appState.createFromTimeline(asBreak: asBreak)) { failed = true } }
    }
}

private extension String {
    /// "вс, 18 октября" in Russian / Kazakh; English keeps "Sun, 18 October".
    func lowercasedUnlessEnglish(_ locale: Locale) -> String {
        locale.identifier.hasPrefix("en") ? self : lowercased(with: locale)
    }
}
