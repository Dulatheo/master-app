import Foundation

/// New selections carry bytes; saved photos carry only an immutable ID.
/// Keeping references separate from downloaded thumbnails prevents a failed
/// image download from deleting an attachment on the next profile save.
struct ProfilePhoto: Codable, Identifiable, Equatable {
    var id = UUID()
    var data: Data?
}

struct ProfilePhotos: Codable, Equatable {
    var avatar: ProfilePhoto?
    enum CodingKeys: String, CodingKey { case avatar }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(avatar, forKey: .avatar)
    }
}

enum BackendDate {
    // Formatters are costly to create (ICU loads locale data), and `day` runs in
    // view bodies, so they are built once. Formatting/parsing is thread-safe.
    private static let fractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
    private static let whole: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let dayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = BookingCalendar.calendar
        formatter.timeZone = BookingCalendar.calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()
    static func string(_ date: Date) -> String { fractional.string(from: date) }
    static func parse(_ string: String) -> Date? { fractional.date(from: string) ?? whole.date(from: string) }
    static func day(_ date: Date) -> String { dayFormatter.string(from: date) }
    static func parseDay(_ day: String) -> Date? { parse(day + "T00:00:00+05:00") }
}

struct BackendService: Codable {
    var id: UUID
    var name: String
    var minutes: Int
    var priceMinor: Int
    var color: String?
    init(_ service: BookingService) {
        id = service.id; name = service.name; minutes = service.minutes; color = service.resolvedColor
        let price = service.price.multipliedReportingOverflow(by: 100)
        priceMinor = price.overflow ? -1 : price.partialValue
    }
    var bookingService: BookingService { BookingService(id: id, name: name, minutes: minutes, price: priceMinor / 100, color: color) }
    var catalogService: MockService { MockService(id: id, name: name, duration: Strings.Common.minutesShort(minutes), price: BookingCalendar.money(priceMinor / 100), color: color) }
}

struct BackendProfile: Codable {
    var workplaces: [Workplace]?
    var defaultWorkplaceId: UUID?
    var workIntervals: [WorkInterval]?
    var firstName, lastName, email: String
    var dateOfBirth: String?
    var specialization: String?
    var experienceIndex: Int?
    var city, region, address, apartment, floor, entrance, additionalInfo: String
    var timezone = "Asia/Almaty"
    var currency = "KZT"
    var photos: ProfilePhotos?
    var services: [BackendService]
    var hours: Hours
    struct Hours: Codable {
        var weekdays: [Int]; var start, end, breakStart, breakEnd: Int
        var days: [Day]?
        struct Day: Codable { var weekday, start, end: Int }
    }
    init(_ draft: RegistrationDraft) throws {
        workplaces = draft.workplaces; defaultWorkplaceId = draft.defaultWorkplaceId; workIntervals = draft.workIntervals
        firstName = draft.firstName.trimmingCharacters(in: .whitespacesAndNewlines)
        photos = draft.photos
        lastName = draft.lastName.trimmingCharacters(in: .whitespacesAndNewlines)
        email = draft.email.trimmingCharacters(in: .whitespacesAndNewlines)
        dateOfBirth = draft.dateOfBirth.map(BackendDate.day)
        specialization = draft.specialization; experienceIndex = draft.experienceIndex
        city = draft.city; region = draft.region; address = draft.address; apartment = draft.apartment
        floor = draft.floor; entrance = draft.entrance; additionalInfo = draft.additionalInfo
        services = try draft.services.map {
            let minutes = BookingCalendar.durationMinutes($0.duration)
            guard let price = Int($0.price.filter(\.isNumber)), (0...10_000_000).contains(price), (5...720).contains(minutes) else {
                throw BackendError.server(400, L("backend.invalidService"))
            }
            return BackendService(BookingService(id: $0.id, name: $0.name, minutes: minutes, price: price, color: $0.resolvedColor))
        }
        hours = Hours(weekdays: draft.selectedWeekdays.sorted(), start: BookingCalendar.minuteOfDay(draft.workStart),
            end: BookingCalendar.minuteOfDay(draft.workEnd), breakStart: BookingCalendar.minuteOfDay(draft.breakStart), breakEnd: BookingCalendar.minuteOfDay(draft.breakEnd),
            days: draft.selectedWeekdays.sorted().compactMap { weekday in
                draft.dayHours[weekday].map { Hours.Day(weekday: weekday, start: BookingCalendar.minuteOfDay($0.start), end: BookingCalendar.minuteOfDay($0.end)) }
            })
    }
    func applying(to draft: RegistrationDraft) -> RegistrationDraft {
        var result = draft
        result.workplaces=workplaces; result.defaultWorkplaceId=defaultWorkplaceId; result.workIntervals=workIntervals
        result.photos = photos ?? ProfilePhotos()
        result.firstName = firstName; result.lastName = lastName; result.email = email
        result.dateOfBirth = dateOfBirth.flatMap(BackendDate.parseDay)
        result.specialization = specialization; result.experienceIndex = experienceIndex
        result.city = city; result.region = region; result.address = address; result.apartment = apartment
        result.floor = floor; result.entrance = entrance; result.additionalInfo = additionalInfo
        result.services = services.map(\.catalogService)
        result.selectedWeekdays = Set(hours.weekdays)
        let today = Date()
        result.workStart = BookingCalendar.date(on: today, minute: hours.start) ?? today
        result.workEnd = BookingCalendar.date(on: today, minute: hours.end) ?? today
        result.breakStart = BookingCalendar.date(on: today, minute: hours.breakStart) ?? today
        result.breakEnd = BookingCalendar.date(on: today, minute: hours.breakEnd) ?? today
        result.dayHours = Dictionary((hours.days ?? []).compactMap { day in
            guard let start = BookingCalendar.date(on: today, minute: day.start), let end = BookingCalendar.date(on: today, minute: day.end) else { return nil }
            return (day.weekday, DayHours(start: start, end: end))
        }, uniquingKeysWith: { first, _ in first })
        return result
    }
    enum CodingKeys: String, CodingKey {
        case workplaces, defaultWorkplaceId, workIntervals
        case firstName, lastName, email, dateOfBirth, specialization, experienceIndex, city, region, address, apartment, floor, entrance, additionalInfo, timezone, currency, services, hours, photos
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encodeIfPresent(workplaces, forKey: .workplaces)
        try values.encodeIfPresent(defaultWorkplaceId, forKey: .defaultWorkplaceId)
        try values.encodeIfPresent(workIntervals, forKey: .workIntervals)
        try values.encode(firstName, forKey: .firstName); try values.encode(lastName, forKey: .lastName)
        try values.encode(email, forKey: .email); try values.encode(dateOfBirth, forKey: .dateOfBirth)
        try values.encode(specialization, forKey: .specialization); try values.encode(experienceIndex, forKey: .experienceIndex)
        try values.encode(city, forKey: .city); try values.encode(region, forKey: .region)
        try values.encode(address, forKey: .address); try values.encode(apartment, forKey: .apartment)
        try values.encode(floor, forKey: .floor); try values.encode(entrance, forKey: .entrance)
        try values.encode(additionalInfo, forKey: .additionalInfo); try values.encode(timezone, forKey: .timezone)
        try values.encode(currency, forKey: .currency); try values.encode(services, forKey: .services)
        try values.encode(hours, forKey: .hours)
        try values.encodeIfPresent(photos, forKey: .photos)
    }
}

struct BackendMaster: Decodable {
    var id: UUID
    var phone: String
    var profileComplete: Bool
    var profile: BackendProfile?
    enum CodingKeys: String, CodingKey { case id, phone, profileComplete, profile }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        phone = try values.decode(String.self, forKey: .phone)
        profileComplete = try values.decode(Bool.self, forKey: .profileComplete)
        profile = profileComplete ? try values.decode(BackendProfile.self, forKey: .profile) : nil
    }
}

struct BackendContact: Codable {
    var blocked: Bool? = nil
    /// Read only; never sent (nil is omitted when encoding).
    var discount: ClientDiscount? = nil
    var id: UUID
    var name, phone, note: String
    init(id: UUID, name: String, phone: String, note: String) {
        self.id = id; self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.phone = Self.normalizedPhone(phone); self.note = note.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    init(_ client: Client) { self.init(id: client.id, name: client.name, phone: client.phone, note: client.note ?? "") }
    static func normalizedPhone(_ value: String) -> String {
        var digits = Client.phoneDigits(value)
        if digits.count == 10 { digits = "7" + digits }
        if digits.count == 11 && digits.first == "8" { digits = "7" + digits.dropFirst() }
        return "+" + digits
    }
    func client(upcoming: String? = nil) -> Client {
        Client(id: id, name: name, phone: phone,
            initials: name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
            segment: nil, visitCount: 0, lastVisit: Strings.AddClient.noVisits,
            totalSpent: "—", averageCheck: "—", upcomingVisit: upcoming, note: note.isEmpty ? nil : note, visitHistory: [], blocked: blocked ?? false,
            discount: discount)
    }
}

struct BackendEvent: Decodable {
    var workplace: Workplace?
    var id: UUID
    var kind: String
    var clientId: UUID?
    var clientName, clientPhone: String?
    var start, end: Date
    var services: [BackendService]
    var note: String
    var remindClient: Bool
    var status: String
    /// When the booking (or the client's request) was made; "5 мин назад" on request cards.
    var createdAt: Date?
    var customerNote: String?
    var discount: BookingDiscount?
    /// When the client tapped "Confirm" in the WhatsApp reminder for this visit's current time; nil otherwise.
    var clientConfirmedAt: Date?
    /// What a completed visit came to when the master changed it, in minor units; nil: services minus the discount.
    var finalMinor: Int?
}
extension Booking {
    init(event: BackendEvent) {
        self.init(id: event.id, clientName: event.clientName ?? "", clientPhone: event.clientPhone ?? "", start: event.start,
            services: event.services.map(\.bookingService), note: event.note, remindClient: event.remindClient, isPending: event.status == "pending", workplace: event.workplace,
            createdAt: event.createdAt, customerNote: event.customerNote ?? "", discount: event.discount,
            clientConfirmed: event.clientConfirmedAt != nil, finalAmount: event.finalMinor.map { $0 / 100 })
    }
}
struct BackendNotification: Decodable, Identifiable {
    var id: UUID
    var kind: String
    var createdAt: Date
    var readAt: Date?
    var event: BackendEvent
}
struct NotificationPage: Decodable { var items: [BackendNotification]; var nextCursor: String?; var unreadCount: Int; var pendingCount: Int = 0 }
struct BookingRequestPage: Decodable { var items: [BackendEvent] }
struct HomePage: Decodable { var master: BackendMaster; var events: [BackendEvent]; var closed: Bool; var day: String }
struct DayPage: Decodable { var day: String; var events: [BackendEvent]; var closed: Bool }
struct MarkedDaysPage: Decodable { var days: [String] }
struct ClientListItem: Decodable {
    var id: UUID
    var name, phone, note: String
    var blocked: Bool?
    var visitCount: Int?
    var firstVisitAt: Date?
    var lastVisitAt: Date?
    /// Absent on older servers; such clients simply show no group.
    var group: ClientSegment?
    var discount: ClientDiscount?
    func client() -> Client {
        let count = visitCount ?? 0
        let lastVisit = lastVisitAt.map { BookingCalendar.display($0, date: .abbreviated, time: .omitted) } ?? Strings.AddClient.noVisits
        return Client(id: id, name: name, phone: phone,
            initials: name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased(),
            segment: group, visitCount: count, lastVisit: lastVisit,
            totalSpent: "—", averageCheck: "—", upcomingVisit: nil, note: note.isEmpty ? nil : note, visitHistory: [], blocked: blocked ?? false,
            firstVisitAt: firstVisitAt, lastVisitAt: lastVisitAt, discount: discount)
    }
}
/// GET /clients/:id — totals over completed visits and the next visit.
struct ClientCardPage: Decodable {
    struct Stats: Decodable {
        var visitCount: Int
        var totalMinor: Int
        var averageMinor: Int
        var intervalWeeks: Int?
        var topService: String?
        var firstVisitAt: Date?
        var lastVisitAt: Date?
    }
    var client: ClientListItem
    var stats: Stats
    var next: BackendEvent?
}
struct ClientUpdate: Encodable { var name, phone, note: String }
struct ClientListPage: Decodable { var items: [ClientListItem]; var groups: ClientGroupSettings?; var counts: ClientGroupCounts? }
struct EventListPage: Decodable { var items: [BackendEvent] }
struct HistoryStats: Decodable { var done: Int; var cancelled: Int; var revenue: Int }
struct HistoryPage: Decodable { var items: [BackendEvent]; var monthDone: Int; var nextCursor: String?; var stats: HistoryStats }
struct BookingPageView: Decodable { var bookingPage: BackendBookingPage?; var monthDone: Int }
struct CustomServicePage: Decodable { var items: [BackendCustomService] }
struct ClosedDaysPage: Decodable { var days: [String] }
struct AvailabilityPage: Decodable { var starts: [Date] }
struct BackendBookingPage: Decodable { var slug: String; var enabled: Bool; var autoConfirm: Bool?; var clientsOnly: Bool? }
struct BackendWorkspace: Decodable {
    var bookingPage: BackendBookingPage?
    var master: BackendMaster
    var clients: [BackendContact]
    var events: [BackendEvent]
    var closedDays: [String]
    var customServices: [BackendCustomService]?
}
struct BackendCustomService: Codable, Identifiable, Equatable { var id: UUID; var name: String }
struct CodeChallenge: Decodable { var challengeId: UUID; var expiresAt: Date; var retryAfterSeconds: Int }
struct VerifiedSession: Decodable { var token: String; var expiresAt: Date; var master: BackendMaster }
struct CreatedID: Decodable { var id: UUID }
struct CreatedBookings: Decodable { var ids: [UUID] }
struct EmptyResponse: Decodable {}
struct SavedProfile: Decodable { var profile: BackendProfile }
struct CreateContactRequest: Encodable { var client: BackendContact }
struct CreateBookingsRequest: Encodable {
    var expectedWorkplaces: [Workplace?]? = nil
    var client: BackendContact
    var services: [BackendService]
    var starts: [String]
    var note: String
    var remindClient: Bool
    /// When the reminder goes out; nil: the master's default at that time.
    var reminderLead: ReminderLead? = nil
    /// "Перерыв после услуги" in minutes; 0 for none.
    var bufferMinutes = 0
    /// Omitted: no discount.
    var discount: Discount? = nil
    struct Discount: Encodable, Hashable {
        var source: String
        var id: UUID? = nil
        var kind: String? = nil
        var value: Int? = nil
    }
}
struct CreateBreakRequest: Encodable { var start: String; var minutes: Int }
