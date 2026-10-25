import Foundation

enum ServicePalette {
    static let colors = ["#0F766E", "#2563EB", "#7C3AED", "#BE185D", "#B45309", "#15803D", "#4338CA", "#B91C1C"]
    static func defaultColor(for id: UUID) -> String {
        colors[(Int(id.uuidString.prefix(2), radix: 16) ?? 0) % colors.count]
    }
}

/// Values are captured per visit; editing them never changes the service catalog.
struct BookingService: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var minutes: Int
    var price: Int
    var color: String? = nil
    var resolvedColor: String { color ?? ServicePalette.defaultColor(for: id) }
}

struct Booking: Identifiable {
    var id = UUID()
    var clientName: String
    var clientPhone: String
    var start: Date
    var services: [BookingService]
    var note: String
    var remindClient: Bool
    var isPending = false
    var workplace: Workplace?
    var createdAt: Date? = nil
    /// What the client wrote when requesting online ("От клиента").
    var customerNote = ""
    /// "Перерыв после услуги" kept by the local session, so restoring a booking brings its break back.
    var bufferMinutes = 0
    /// What the booking was given; later changes to the client's discount never rewrite it.
    var discount: BookingDiscount? = nil

    var minutes: Int { services.reduce(0) { $0 + $1.minutes } }
    /// Before the discount.
    var fullPrice: Int { services.reduce(0) { $0 + $1.price } }
    /// What the client pays; every total in the app counts this.
    var price: Int { fullPrice - (discount?.amount ?? 0) }
    var end: Date { start.addingTimeInterval(Double(minutes) * 60) }
    var serviceNames: String { services.map(\.name).joined(separator: ", ") }
}

struct BookingHours {
    var weekdays: Set<Int> // Monday = 0
    var start: Int
    var end: Int
    var breakStart: Int
    var breakEnd: Int
    /// Per-weekday overrides of start..<end.
    var days: [Int: Range<Int>] = [:]
    var intervals: [WorkInterval]?

    func range(on day: Date, calendar: Calendar = BookingCalendar.calendar) -> Range<Int>? {
        if let intervals {
            let key = BackendDate.day(day)
            let overrides = intervals.filter { $0.date == key }
            let weekday = (calendar.component(.weekday, from: day) + 5) % 7
            let active = overrides.isEmpty ? intervals.filter { $0.date == nil && $0.weekday == weekday } : overrides
            guard let start = active.map(\.start).min(), let end = active.map(\.end).max() else { return nil }
            return start..<end
        }
        return range(weekday: (calendar.component(.weekday, from: day) + 5) % 7)
    }

    func range(weekday: Int) -> Range<Int>? {
        let start = days[weekday]?.lowerBound ?? self.start
        let end = days[weekday]?.upperBound ?? self.end
        guard weekdays.contains(weekday), start >= 0, end <= 1440, start < end else { return nil }
        return start..<end
    }
}

struct ScheduleBreak: Identifiable {
    var id = UUID()
    let start: Date
    let minutes: Int
    /// The booking this break follows ("Перерыв после услуги"); it leaves with that booking.
    var parentID: UUID? = nil

    var interval: DateInterval {
        DateInterval(start: start, duration: Double(minutes * 60))
    }
}

enum BookingCalendar {
    // The initial backend supports Kazakhstan. The UI must use the same zone,
    // including when the phone has a different system timezone.
    static var calendar: Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: "Asia/Almaty")!
        result.firstWeekday = 2
        return result
    }
    static func minuteOfDay(_ date: Date, calendar: Calendar = BookingCalendar.calendar) -> Int {
        calendar.component(.hour, from: date) * 60 + calendar.component(.minute, from: date)
    }

    static func date(on day: Date, minute: Int, calendar: Calendar = BookingCalendar.calendar) -> Date? {
        calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: day)
    }

    static func availableStarts(
        on day: Date, minutes: Int, hours: BookingHours,
        busy: [DateInterval], now: Date = Date(), calendar: Calendar = BookingCalendar.calendar
    ) -> [Date] {
        guard minutes > 0, let open = hours.range(on: day, calendar: calendar), open.count >= minutes else { return [] }

        var intervals = busy
        if hours.breakEnd > hours.breakStart,
           let start = date(on: day, minute: hours.breakStart, calendar: calendar),
           let end = date(on: day, minute: hours.breakEnd, calendar: calendar) {
            intervals.append(DateInterval(start: start, end: end))
        }

        return stride(from: open.lowerBound, through: open.upperBound - minutes, by: 15).compactMap { minute in
            guard let start = date(on: day, minute: minute, calendar: calendar), start >= now,
                  let end = calendar.date(byAdding: .minute, value: minutes, to: start),
                  let close = date(on: day, minute: open.upperBound, calendar: calendar), end <= close,
                  !intervals.contains(where: { start < $0.end && end > $0.start }) else { return nil }
            return start
        }
    }

    static func durationMinutes(_ label: String) -> Int {
        let tokens = label.lowercased().split(separator: " ")
        var result = 0
        for index in tokens.indices {
            guard let number = Int(tokens[index]), index + 1 < tokens.count else { continue }
            let unit = tokens[index + 1]
            if ["h", "ч", "сағ"].contains(where: { unit.hasPrefix($0) }) { result += number * 60 }
            if ["min", "мин"].contains(where: { unit.hasPrefix($0) }) { result += number }
        }
        return result
    }

    static func money(_ amount: Int) -> String {
        "\(amount.formatted(.number.grouping(.automatic))) ₸"
    }

    static func time(_ date: Date) -> String { timeFormatter.string(from: date) }

    static func display(_ date: Date, date dateStyle: Date.FormatStyle.DateStyle, time timeStyle: Date.FormatStyle.TimeStyle) -> String {
        date.formatted(Date.FormatStyle(date: dateStyle, time: timeStyle, calendar: calendar, timeZone: calendar.timeZone))
    }
    static var formatStyle: Date.FormatStyle { Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone) }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.timeZone = calendar.timeZone
        return formatter
    }()
}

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

enum AppointmentStatus: Equatable {
    case pending, upcoming, done, cancelled, noShow

    var title: String {
        switch self {
        case .pending: return L("bookingPage.pending")
        case .upcoming: return L("appointment.statusUpcoming")
        case .done: return L("appointment.statusDone")
        case .cancelled: return L("appointment.statusCancelled")
        case .noShow: return L("history.statusNoShow")
        }
    }
    /// Cancelled and missed visits are shown struck through and earn nothing.
    var isOff: Bool { self == .cancelled || self == .noShow }
}

extension AppState {
    func booking(id: UUID) -> Booking? { bookings.first { $0.id == id } }

    func appointmentStatus(_ booking: Booking, now: Date = Date()) -> AppointmentStatus {
        if cancelledAppointmentIDs.contains(booking.id) { return .cancelled }
        if noShowAppointmentIDs.contains(booking.id) { return .noShow }
        if booking.isPending { return .pending }
        return booking.end <= now ? .done : .upcoming
    }

    /// The client's permanent note ("О клиенте") for a booking, matched by phone.
    func clientNote(for booking: Booking) -> String? {
        let digits = Client.phoneDigits(booking.clientPhone)
        let note = clients.first { Client.phoneDigits($0.phone) == digits }?.note?.trimmingCharacters(in: .whitespacesAndNewlines)
        return note?.isEmpty == false ? note : nil
    }

    /// "В прошлый раз": the client's latest completed visit before this one that has a note.
    func lastNotedVisit(before booking: Booking) -> Booking? {
        let digits = Client.phoneDigits(booking.clientPhone)
        return bookings
            .filter { $0.id != booking.id && $0.start < booking.start && Client.phoneDigits($0.clientPhone) == digits }
            .filter { appointmentStatus($0) == .done && !$0.note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .max { $0.start < $1.start }
    }
}

/// "Персональная скидка": a percent or a fixed sum (minor units, as on the server) for one client.
struct ClientDiscount: Codable, Hashable {
    var kind: String
    var value: Int
    var note: String?

    var isPercent: Bool { kind == "percent" }
    /// "−10%" or "−2 000 ₸".
    var badge: String { isPercent ? "−\(value)%" : "−" + BookingCalendar.money(value / 100) }
    /// Off a visit of [total] tenge, in whole tenge and never more than the visit (as the server counts).
    func amount(of total: Int) -> Int {
        guard total > 0 else { return 0 }
        let raw = isPercent ? Int((Double(total) * Double(value) / 100).rounded()) : value / 100
        return min(total, max(0, raw))
    }
}

/// A discount kept by a booking.
struct BookingDiscount: Decodable, Hashable {
    var kind: String
    var value: Int
    /// "personal", "custom" or "promotion".
    var source: String
    var amountMinor: Int
    /// The promotion's name, kept even if the promotion is later deleted.
    var label: String? = nil
    var amount: Int { amountMinor / 100 }
    /// "персональная", "своя" or "акция «Осень»" in the booking details.
    var sourceTitle: String {
        switch source {
        case "personal": return L("discount.sourcePersonal")
        case "promotion": return String(format: L("discount.sourcePromotion"), label ?? "")
        default: return L("discount.sourceCustom")
        }
    }
    var badge: String { ClientDiscount(kind: kind, value: value).badge }
}

/// What the master picked for a new booking.
enum BookingDiscountChoice: Hashable {
    case personal(ClientDiscount)
    case promotion(Promotion)
    case custom(ClientDiscount)

    var discount: ClientDiscount {
        switch self {
        case .personal(let value), .custom(let value): return value
        case .promotion(let promotion): return promotion.discount
        }
    }
    var request: CreateBookingsRequest.Discount {
        switch self {
        case .personal: return .init(source: "personal")
        case .promotion(let promotion): return .init(source: "promotion", id: promotion.id)
        case .custom(let value): return .init(source: "custom", kind: value.kind, value: value.value)
        }
    }
    func booked(total: Int) -> BookingDiscount {
        let amount = discount.amount(of: total) * 100
        switch self {
        case .personal(let value): return BookingDiscount(kind: value.kind, value: value.value, source: "personal", amountMinor: amount)
        case .promotion(let promotion): return BookingDiscount(kind: promotion.kind, value: promotion.value, source: "promotion", amountMinor: amount, label: promotion.name)
        case .custom(let value): return BookingDiscount(kind: value.kind, value: value.value, source: "custom", amountMinor: amount)
        }
    }

    /// Discounts never add up: the one taking the most off wins; ties keep the personal discount,
    /// then the earlier promotion (as the server does).
    static func best(personal: ClientDiscount?, promotions: [Promotion], total: Int) -> BookingDiscountChoice? {
        let options = (personal.map { [BookingDiscountChoice.personal($0)] } ?? []) + promotions.map { .promotion($0) }
        var best: BookingDiscountChoice? = nil, bestOff = 0
        for option in options {
            let off = option.discount.amount(of: total)
            if off > bestOff { best = option; bestOff = off }
        }
        return best
    }
}

/// "Акции": a discount for all clients on visits within [startsOn, endsOn] (inclusive, the master's days).
struct Promotion: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var kind: String
    var value: Int
    var startsOn: String
    var endsOn: String
    var stopped: Bool

    enum Status { case active, planned, finished }
    var discount: ClientDiscount { ClientDiscount(kind: kind, value: value) }
    func status(today: String) -> Status {
        if stopped || endsOn < today { return .finished }
        return startsOn > today ? .planned : .active
    }
    /// Applies to a visit on [day] ("YYYY-MM-DD").
    func covers(_ day: String) -> Bool { !stopped && startsOn <= day && day <= endsOn }
    var start: Date { BookingCalendar.calendar.date(from: Promotion.parts(startsOn)) ?? Date() }
    var end: Date { BookingCalendar.calendar.date(from: Promotion.parts(endsOn)) ?? Date() }
    static func parts(_ day: String) -> DateComponents {
        let items = day.split(separator: "-").compactMap { Int($0) }
        return DateComponents(year: items.first, month: items.count > 1 ? items[1] : nil, day: items.count > 2 ? items[2] : nil)
    }
    static func day(_ date: Date) -> String { BackendDate.day(date) }
}

struct PromotionsPage: Decodable {
    var items: [Promotion]
    var today: String
}

struct PromotionInput: Encodable {
    var name: String
    var kind: String
    var value: Int
    var startsOn: String
    var endsOn: String
}
