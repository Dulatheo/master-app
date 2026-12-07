import SwiftUI

/// Main screen (design "Главная"): no top bar, so the calendar starts right
/// under the status bar. Below it: booking requests, the selected day's title
/// with its count and total, and that day's appointments -- the only scrolling
/// part. Finished visits turn grey; the list opens on the visit in progress or
/// the next one.
struct HomeView: View {
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var bookings: BookingsStore
    @EnvironmentObject private var bookingRequests: BookingRequestsStore
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var schedule: ScheduleStore
    @EnvironmentObject private var newAppointment: NewAppointmentStore
    @EnvironmentObject private var push: PushCenter
    @State private var date = BookingCalendar.calendar.startOfDay(for: Date())

    /// Days with an appointment, for the calendar's dots.
    private var markedDays: Set<Date> {
        if session.usesBackend { return schedule.markedDays }
        let calendar = BookingCalendar.calendar
        return Set(bookings.bookings.filter { !$0.isPending && bookings.appointmentStatus($0).isOff == false }
            .map { calendar.startOfDay(for: $0.start) })
    }

    var body: some View {
        VStack(spacing: 0) {
            if push.showsBanner() {
                PushDisabledBanner(push: push)
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 10)
                    .transition(.opacity)
            }
            HomeCalendar(selectedDate: $date, markedDays: markedDays)
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 14)

            if session.usesBackend && !bookingRequests.incomingRequests.isEmpty {
                PendingRequestsSection(requests: bookingRequests.incomingRequests)
                    .padding(.bottom, 6)
            }

            HomeDayList(date: date)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: Strings.Home.addClient, style: .dark) {
                newAppointment.open(date: date)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 8)
            .background(AppColor.screenBackground)
        }
        .preferredColorScheme(.light)
        .tint(AppColor.brand)
        .onChange(of: schedule.timelineHighlight) { id in
            if router.screen == .home, let id, let booking = bookings.bookings.first(where: { $0.id == id }) {
                date = BookingCalendar.calendar.startOfDay(for: booking.start)
            }
        }
        .onAppear { schedule.selectHomeDay(date); Task { await bookingRequests.load() } }
        .onChange(of: date) { newDate in Task { await schedule.loadDay(newDate) } }
        .onChange(of: router.screen) { screen in
            // Coming back to Home starts from today and reloads the waiting requests.
            if screen == .home {
                date = BookingCalendar.calendar.startOfDay(for: Date())
                schedule.selectHomeDay(date)
                Task { await bookingRequests.load() }
            }
        }
    }
}

#Preview {
    HomeView().appEnvironment(AppDependencies())
}

/// The selected day's title, count and total over its appointment list.
private struct HomeDayList: View {
    @EnvironmentObject private var schedule: ScheduleStore
    let date: Date

    var body: some View {
        // Statuses follow the clock; a minute is fine-grained enough.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let entries = schedule.scheduleEntries(on: date).filter { $0.status != .pending }
            let items = HomeItem.items(entries, on: date, now: context.date)
            VStack(spacing: 0) {
                header(items)
                    .padding(.horizontal, 22)
                    .padding(.top, 8)
                    .padding(.bottom, 6)
                HomeItemList(date: date, items: items, closed: schedule.isDayClosed(date))
            }
        }
    }

    private func header(_ items: [HomeItem]) -> some View {
        let paid = items.filter { !$0.entry.isBreak }
        let total = paid.reduce(0) { $0 + (Int($1.entry.price?.filter(\.isNumber) ?? "") ?? 0) }
        return HStack(alignment: .firstTextBaseline) {
            Text(Self.title(date))
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(AppColor.ink)
            Spacer(minLength: 8)
            if !paid.isEmpty {
                Text("\(Self.count(paid.count)) · \(BookingCalendar.money(total))")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(AppColor.textSecondary)
            }
        }
    }

    private static var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    /// "Сегодня, 3 сентября" / "Пятница, 5 сентября".
    static func title(_ date: Date) -> String {
        let style = BookingCalendar.formatStyle.locale(locale)
        let day = date.formatted(style.day().month(.wide))
        if BookingCalendar.calendar.isDateInToday(date) { return String(format: L("home.todayTitle"), day) }
        return date.formatted(style.weekday(.wide)).capitalized(with: locale) + ", " + day
    }

    /// "1 запись", "3 записи", "5 записей".
    static func count(_ value: Int) -> String {
        let language = LocalizationManager.shared.currentLanguage
        let code = language == .system ? Locale.current.languageCode : language.rawValue
        let form: String
        if code == "en" { form = value == 1 ? "One" : "Many" }
        else if (11...14).contains(value % 100) { form = "Many" }
        else if value % 10 == 1 { form = "One" }
        else if (2...4).contains(value % 10) { form = "Few" }
        else { form = "Many" }
        return String(format: L("home.appointments" + form), value)
    }
}

/// One row of the day list with its place in time.
private struct HomeItem: Identifiable {
    enum Phase: Equatable { case done, now, next }
    let entry: ScheduleEntry
    let phase: Phase
    /// 0...1 through the visit, for the progress bar of the current one.
    let progress: Double
    var id: UUID { entry.id }

    /// Past days are all done, future days all upcoming; today follows the clock.
    static func items(_ entries: [ScheduleEntry], on date: Date, now: Date) -> [HomeItem] {
        let calendar = BookingCalendar.calendar
        let day = calendar.startOfDay(for: date), today = calendar.startOfDay(for: now)
        let minute = BookingCalendar.minuteOfDay(now)
        return entries.map { entry in
            let parts = entry.time.split(separator: ":").compactMap { Int($0) }
            let start = parts.count == 2 ? parts[0] * 60 + parts[1] : 0
            let end = start + entry.durationMinutes
            let phase: Phase = day < today ? .done : day > today ? .next
                : end <= minute ? .done : start <= minute ? .now : .next
            let progress = phase == .now && end > start ? Double(minute - start) / Double(end - start) : 0
            return HomeItem(entry: entry, phase: phase, progress: progress)
        }
    }
}

/// The scrolling list. Today opens on the visit in progress, or the next one
/// (the last visit once all are over), and follows smoothly as visits finish;
/// other days open at the top.
private struct HomeItemList: View {
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var schedule: ScheduleStore
    let date: Date
    let items: [HomeItem]
    let closed: Bool
    @State private var viewport: CGFloat = 1

    private static let fade = Color(hex: 0xF2F6F4)
    private static let topInset: CGFloat = 14

    private var focus: UUID? {
        guard BookingCalendar.calendar.isDateInToday(date) else { return nil }
        return items.first(where: { $0.phase != .done })?.id ?? items.last?.id
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(showsIndicators: false) {
                VStack(spacing: 6) {
                    Color.clear.frame(height: 0).id(Self.top)
                    if session.usesBackend && !schedule.hasLoadedDay(date) && schedule.dayLoadFailed != BackendDate.day(date) {
                        ProgressView()
                            .tint(AppColor.brand)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 48)
                    } else if items.isEmpty {
                        emptyCard
                    }
                    ForEach(items) { item in
                        HomeItemRow(item: item).id(item.id)
                            .modifier(NewBlockGlow(active: schedule.timelineHighlight == item.id))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, Self.topInset)
                .padding(.bottom, 12)
            }
            .background(GeometryReader { geometry in
                Color.clear
                    .onAppear { viewport = max(1, geometry.size.height) }
                    .onChange(of: geometry.size.height) { viewport = max(1, $0) }
            })
            // Pull to reload bookings and requests from the server.
            // The workspace refresh also reloads the waiting requests; a second
            // request for them here would only supersede that read.
            .refreshable { await session.refreshWorkspace() }
            .overlay(alignment: .top) {
                LinearGradient(colors: [Self.fade, Self.fade.opacity(0)], startPoint: .top, endPoint: .bottom)
                    .frame(height: 28)
                    .allowsHitTesting(false)
            }
            .onChange(of: schedule.timelineHighlight) { id in if let id { reveal(proxy, to: id, height: viewport, animated: true) } }
            .onChange(of: items.map(\.id)) { _ in if let id = schedule.timelineHighlight { reveal(proxy, to: id, height: viewport, animated: true) } }
            .onAppear { reveal(proxy, to: schedule.timelineHighlight ?? focus, height: viewport, animated: false) }
            .onChange(of: focus) { reveal(proxy, to: schedule.timelineHighlight ?? $0, height: viewport, animated: true) }
            // The first pass runs before the list is measured; place it again once it is.
            .onChange(of: viewport) { reveal(proxy, to: schedule.timelineHighlight ?? focus, height: $0, animated: false) }
        }
        // A new list for each day, so it opens in place with that day's rows.
        .id(date)
    }

    private static let top = "home-list-top"

    /// The focused row sits `topInset` below the top edge, like the list's padding.
    private func reveal(_ proxy: ScrollViewProxy, to target: UUID?, height: CGFloat, animated: Bool) {
        // After the rows are laid out; scrolling sooner has no effect.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            let move = {
                if let target, height > 1 { proxy.scrollTo(target, anchor: UnitPoint(x: 0.5, y: Self.topInset / height)) }
                else if let target { proxy.scrollTo(target, anchor: .top) }
                else { proxy.scrollTo(Self.top, anchor: .top) }
            }
            if animated { withAnimation(.easeInOut(duration: 0.5)) { move() } } else { move() }
        }
    }

    /// A day off by the work schedule, as opposed to a day closed by hand.
    private var isDayOff: Bool { !closed && schedule.bookingHours.range(on: date) == nil }

    private var emptyCard: some View {
        VStack(spacing: 6) {
            Text(closed ? Strings.Schedule.dayClosedNotice : isDayOff ? Strings.Schedule.dayOffNotice : L("home.dayEmptyTitle"))
                .font(.system(size: 14.5, weight: .bold))
                .foregroundColor(AppColor.ink)
                .multilineTextAlignment(.center)
            if isDayOff {
                WorkScheduleButton().padding(.top, 6)
            } else if !closed {
                Text(L("home.dayEmptySubtitle"))
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundColor(AppColor.textSecondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .padding(.horizontal, 20)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
    }
}

/// A visit of the day: grey once finished, outlined with a progress bar while
/// it runs. Breaks have a dashed border and no price.
private struct HomeItemRow: View {
    @EnvironmentObject private var dependencies: AppDependencies
    @EnvironmentObject private var bookings: BookingsStore
    let item: HomeItem
    @State private var writingNote = false

    private static let doneFill = Color(hex: 0xE6EBE9)
    private static let doneTimeFill = Color(hex: 0xDAE1DE)
    private static let doneTime = Color(hex: 0x9AA2AA)
    private static let doneName = Color(hex: 0x8A939B)
    private static let doneSub = Color(hex: 0xA3ABB2)
    private static let doneTag = Color(hex: 0x7B848D)
    private static let greyBar = Color(hex: 0xC3CBC7)
    private static let breakFill = Color(hex: 0xF7F9F8)
    private static let breakBorder = Color(hex: 0xD5DDD9)
    private static let timeFill = Color(hex: 0xF2F6F4)
    private static let nowTag = Color(hex: 0x0B7A58)
    private static let nowTagFill = Color(hex: 0xE3F3EC)

    private var entry: ScheduleEntry { item.entry }
    private var done: Bool { item.phase == .done }
    private var now: Bool { item.phase == .now }
    private var hasNote: Bool {
        !(bookings.booking(id: entry.id)?.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    var body: some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(done || entry.isBreak ? Self.greyBar : ServicePalette.display(entry.serviceColor))
                .frame(width: 4)
                .padding(.vertical, 2)
            Text(entry.time)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(done ? Self.doneTime : (now ? .white : AppColor.ink))
                .frame(width: 50, height: 42)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(done ? Self.doneTimeFill : (now ? AppColor.brand : Self.timeFill)))
            VStack(alignment: .leading, spacing: 1) {
                Text(entry.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(done ? Self.doneName : AppColor.ink)
                Text(entry.subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(done ? Self.doneSub : AppColor.textSecondary)
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if !entry.isBreak, let price = entry.price {
                    if let full = entry.fullPrice {
                        // Discounted: the full price struck through, then what the client pays.
                        Text(full).font(.system(size: 11)).strikethrough().foregroundColor(Self.doneSub)
                        HStack(spacing: 3) {
                            PriceTagIcon(size: 10)
                            Text(price).font(.system(size: 12, weight: .semibold))
                        }
                        .foregroundColor(DiscountStyle.text)
                        .opacity(done ? 0.75 : 1)
                    } else {
                        Text(price)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(done ? Self.doneSub : AppColor.textSecondary)
                    }
                }
                HStack(spacing: 5) {
                    if hasNote && !entry.isBreak {
                        Image(systemName: "note.text")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(Color(hex: 0x9AA2AA))
                            .accessibilityLabel(L("clientCard.note"))
                    }
                    if (done && !entry.isBreak) || now {
                        Text(done ? L("appointment.statusDone") : L("home.inProgress"))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(done ? Self.doneTag : Self.nowTag)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 8)
                            .background(Capsule().fill(done ? Self.doneTimeFill : Self.nowTagFill))
                    }
                }
                // A finished visit without a note: one tap opens the sheet ready to write.
                if done && !entry.isBreak && !hasNote && bookings.booking(id: entry.id) != nil {
                    Button { writingNote = true } label: {
                        Text(L("visitNote.homeChip"))
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(Self.nowTag)
                            .padding(.vertical, 2)
                            .padding(.horizontal, 8)
                            .overlay(Capsule().strokeBorder(Color(hex: 0xCFE5DA), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home-note-chip")
                }
            }
            .fixedSize()
        }
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(done ? Self.doneFill : (entry.isBreak ? Self.breakFill : AppColor.cardBackground)))
        .overlay(alignment: .bottomLeading) {
            if now && !entry.isBreak {
                GeometryReader { geometry in
                    Rectangle().fill(AppColor.brand)
                        .frame(width: geometry.size.width * item.progress, height: 3)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(border)
        .animation(.easeInOut(duration: 0.6), value: item.phase)
        .modifier(AppointmentDetailOnTap(bookingID: entry.id, isEnabled: !entry.isBreak))
        .sheet(isPresented: $writingNote) {
            AppointmentDetailSheet(bookingID: entry.id, startEditing: true).appEnvironment(dependencies)
        }
    }

    @ViewBuilder private var border: some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        if entry.isBreak && !done {
            shape.strokeBorder(Self.breakBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
        } else if now {
            shape.strokeBorder(AppColor.brand, lineWidth: 1.5)
        }
    }
}
