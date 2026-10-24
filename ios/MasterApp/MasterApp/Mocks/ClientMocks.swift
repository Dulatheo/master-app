import Foundation

/// A client's group from completed visits, decided by the server with the
/// master's thresholds ("Группы клиентов"). A client may belong to none.
enum ClientSegment: String, CaseIterable, Hashable, Decodable {
    case new
    case regular
    case lapsed

    /// Status pill: "Новый", "Постоянный", "Давно не был".
    var chipTitle: String {
        switch self {
        case .regular: return L("clientSegment.regular")
        case .new: return L("clientSegment.new")
        case .lapsed: return L("clientSegment.longTimeNoSee")
        }
    }
    /// Filter chip and group title: "Новые", "Постоянные", "Давно не были".
    var groupTitle: String { L("clientGroups." + rawValue) }
}

/// One row in a client's visit history.
struct ClientVisit: Identifiable {
    let id = UUID()
    let service: String
    let date: String
    let price: String
}

/// `Hashable` (by `id` alone) so `NavigationLink(value:)` /
/// `.navigationDestination(for: Client.self)` can push a Client Detail
/// screen straight from the Clients list `NavigationStack`.
struct Client: Identifiable, Hashable {
    var id = UUID()
    let name: String
    let phone: String
    let initials: String
    let segment: ClientSegment?
    let visitCount: Int
    let lastVisit: String
    let totalSpent: String
    let averageCheck: String
    let upcomingVisit: String?
    let note: String?
    let visitHistory: [ClientVisit]
    var blocked = false
    var firstVisitAt: Date? = nil
    var lastVisitAt: Date? = nil
    /// "Персональная скидка", applied to new bookings by default.
    var discount: ClientDiscount? = nil

    static func == (lhs: Client, rhs: Client) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }

    static func phoneDigits(_ value: String) -> String {
        value.compactMap { $0.wholeNumberValue }.map(String.init).joined()
    }

    func matches(search: String) -> Bool {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        if name.localizedCaseInsensitiveContains(query) { return true }
        let digits = Self.phoneDigits(query)
        return !digits.isEmpty && !query.contains(where: \.isLetter)
            && Self.phoneDigits(phone).contains(digits)
    }
}

enum ClientMocks {
    static let all: [Client] = [
        Client(
            name: "Айсулу Тлеубаева",
            phone: "+7 (701) 234 - 56 - 78",
            initials: "АТ",
            segment: .regular,
            visitCount: 14,
            lastVisit: "21 авг",
            totalSpent: "168 000 ₸",
            averageCheck: "12 000 ₸",
            upcomingVisit: "Сегодня, 10:00 · Окрашивание корней",
            note: "Аллергия на аммиак — только безаммиачная краска. Приходит на 10 минут раньше.",
            visitHistory: [
                ClientVisit(service: "Окрашивание корней", date: "21 авг", price: "12 000 ₸"),
                ClientVisit(service: "Стрижка и укладка", date: "7 авг", price: "9 000 ₸"),
                ClientVisit(service: "Однотонное окрашивание", date: "17 июл", price: "15 000 ₸"),
            ]
        ),
        Client(
            name: "Алина Дюсенова",
            phone: "+7 (702) 345 - 67 - 89",
            initials: "АД",
            segment: .lapsed,
            visitCount: 3,
            lastVisit: "14 мар",
            totalSpent: "27 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Маникюр", date: "14 мар", price: "7 000 ₸"),
                ClientVisit(service: "Педикюр", date: "2 фев", price: "8 000 ₸"),
            ]
        ),
        Client(
            name: "Гульмира Абаева",
            phone: "+7 (705) 456 - 78 - 90",
            initials: "ГА",
            segment: .regular,
            visitCount: 9,
            lastVisit: "30 авг",
            totalSpent: "81 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Стрижка и укладка", date: "30 авг", price: "9 000 ₸"),
                ClientVisit(service: "Брови и ресницы", date: "2 авг", price: "6 000 ₸"),
            ]
        ),
        Client(
            name: "Дана Жумабекова",
            phone: "+7 (707) 123 - 45 - 67",
            initials: "ДЖ",
            segment: .new,
            visitCount: 1,
            lastVisit: "6 сен",
            totalSpent: "12 000 ₸",
            averageCheck: "12 000 ₸",
            upcomingVisit: "Сб, 6 сен · 14:00 · Однотонное окрашивание",
            note: nil,
            visitHistory: [
                ClientVisit(service: "Однотонное окрашивание", date: "6 сен", price: "12 000 ₸"),
            ]
        ),
        Client(
            name: "Елена Соколова",
            phone: "+7 (708) 234 - 56 - 78",
            initials: "ЕС",
            segment: .regular,
            visitCount: 22,
            lastVisit: "1 сен",
            totalSpent: "234 000 ₸",
            averageCheck: "10 500 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Маникюр", date: "1 сен", price: "7 000 ₸"),
                ClientVisit(service: "Педикюр", date: "18 авг", price: "8 000 ₸"),
                ClientVisit(service: "Маникюр", date: "4 авг", price: "7 000 ₸"),
            ]
        ),
        Client(
            name: "Жанна Каримова",
            phone: "+7 (747) 345 - 67 - 89",
            initials: "ЖК",
            segment: .regular,
            visitCount: 6,
            lastVisit: "25 авг",
            totalSpent: "54 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Стрижка", date: "25 авг", price: "6 000 ₸"),
                ClientVisit(service: "Укладка", date: "1 авг", price: "5 000 ₸"),
            ]
        ),
        Client(
            name: "Зарина Нурлан",
            phone: "+7 (775) 456 - 78 - 90",
            initials: "ЗН",
            segment: .lapsed,
            visitCount: 4,
            lastVisit: "2 фев",
            totalSpent: "36 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Стрижка и укладка", date: "2 фев", price: "9 000 ₸"),
            ]
        ),
    ]

    static var newThisMonthCount: Int {
        all.filter { $0.segment == .new }.count
    }
}

/// Shared input formatting for client forms; API normalization strips punctuation.
/// Kazakhstan numbers in the "add from contacts" sheet: only the 10 digits after +7 are kept.
enum KazakhPhone {
    /// Digits typed into the masked field. A leading 7 or 8 is the country code (or the mask's own "+7").
    static func digits(fromInput value: String) -> String {
        var digits = value.filter { $0 >= "0" && $0 <= "9" }
        if digits.hasPrefix("7") || digits.hasPrefix("8") { digits.removeFirst() }
        return String(digits.prefix(10))
    }
    /// A number from the address book: "8 705…", "+7 705…", "7705…" or already "705…".
    static func digits(fromContact value: String) -> String {
        let digits = value.filter { $0 >= "0" && $0 <= "9" }
        return digits.count > 10 ? Self.digits(fromInput: digits) : String(digits.prefix(10))
    }
    /// "+7 (705", "+7 (705) 812", "+7 (705) 812-34", "+7 (705) 812-34-56".
    static func mask(_ digits: String) -> String {
        guard !digits.isEmpty else { return "" }
        let d = Array(digits)
        var result = "+7 (" + String(d.prefix(3))
        if d.count >= 3 { result += ")" }
        if d.count > 3 { result += " " + String(d[3..<min(6, d.count)]) }
        if d.count > 6 { result += "-" + String(d[6..<min(8, d.count)]) }
        if d.count > 8 { result += "-" + String(d[8..<min(10, d.count)]) }
        return result
    }
}

enum ContactPhoneFormat {
    static func format(_ value: String) -> String {
        var digits = String(value.filter { $0 >= "0" && $0 <= "9" }.prefix(15))
        guard !digits.isEmpty else { return value.hasPrefix("+") ? "+" : "" }
        if !value.hasPrefix("+") {
            if digits.count == 11 && (digits.hasPrefix("7") || digits.hasPrefix("8")) { digits.removeFirst() }
            digits = "7" + String(digits.prefix(10))
        }
        guard digits.hasPrefix("7"), digits.count <= 11 else { return "+" + digits }
        var result = "+7"
        for (index, digit) in digits.dropFirst().enumerated() {
            switch index {
            case 0: result += " ("
            case 3: result += ") "
            case 6, 8: result += " - "
            default: break
            }
            result.append(digit)
        }
        return result
    }
}
