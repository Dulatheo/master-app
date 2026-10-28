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

