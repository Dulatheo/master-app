import Foundation

/// Which filter chip a client falls under on the Clients list.
enum ClientSegment: CaseIterable, Hashable {
    case regular
    case new
    case longTimeNoSee

    var chipTitle: String {
        switch self {
        case .regular: return "Regular"
        case .new: return "New"
        case .longTimeNoSee: return "Haven't been in a while"
        }
    }
}

/// One row in a client's visit history. No identifiers of its own, but
/// it's nested inside `Client` -- see the data-residency note there --
/// so a real backend record for this still has to live wherever the
/// parent `Client` record lives.
struct ClientVisit: Identifiable {
    let id = UUID()
    let service: String
    let date: String
    let price: String
}

/// `Hashable` (by `id` alone) so `NavigationLink(value:)` /
/// `.navigationDestination(for: Client.self)` can push a Client Detail
/// screen straight from the Clients list `NavigationStack`.
///
/// **Data residency:** `name`, `phone`, and `note` are personal data of a
/// Kazakhstani client (and `note` can drift into health-adjacent
/// territory, e.g. allergy warnings -- a stricter special category under
/// KZ law). Per Kazakhstan's Personal Data Law (No. 94-V), the real
/// backend record this maps to must live in a database physically hosted
/// in Kazakhstan, not directly in AWS. `segment`, `visitCount`,
/// `lastVisit`, `totalSpent`, `averageCheck`, `upcomingVisit`, and
/// `visitHistory` are derived/business data with no residency
/// requirement on their own, but stay part of the same record here for
/// simplicity -- a real split could compute them from KZ-hosted source
/// data and cache the aggregates elsewhere.
struct Client: Identifiable, Hashable {
    let id = UUID()
    let name: String
    let phone: String
    let initials: String
    let segment: ClientSegment
    let visitCount: Int
    let lastVisit: String
    let totalSpent: String
    let averageCheck: String
    let upcomingVisit: String?
    let note: String?
    let visitHistory: [ClientVisit]

    static func == (lhs: Client, rhs: Client) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum ClientMocks {
    static let all: [Client] = [
        Client(
            name: "Aisulu Tleubayeva",
            phone: "+7 (701) 234 - 56 - 78",
            initials: "AT",
            segment: .regular,
            visitCount: 14,
            lastVisit: "Aug 21",
            totalSpent: "168 000 ₸",
            averageCheck: "12 000 ₸",
            upcomingVisit: "Today, 10:00 · Root coloring",
            note: "Allergic to ammonia -- ammonia-free dye only. Arrives 10 min early.",
            visitHistory: [
                ClientVisit(service: "Root coloring", date: "Aug 21", price: "12 000 ₸"),
                ClientVisit(service: "Haircut + styling", date: "Aug 7", price: "9 000 ₸"),
                ClientVisit(service: "Single-tone coloring", date: "Jul 17", price: "15 000 ₸"),
            ]
        ),
        Client(
            name: "Alina Dyussenova",
            phone: "+7 (702) 345 - 67 - 89",
            initials: "AD",
            segment: .longTimeNoSee,
            visitCount: 3,
            lastVisit: "Mar 14",
            totalSpent: "27 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Manicure", date: "Mar 14", price: "7 000 ₸"),
                ClientVisit(service: "Pedicure", date: "Feb 2", price: "8 000 ₸"),
            ]
        ),
        Client(
            name: "Gulmira Abayeva",
            phone: "+7 (705) 456 - 78 - 90",
            initials: "GA",
            segment: .regular,
            visitCount: 9,
            lastVisit: "Aug 30",
            totalSpent: "81 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Haircut + styling", date: "Aug 30", price: "9 000 ₸"),
                ClientVisit(service: "Brows & lashes", date: "Aug 2", price: "6 000 ₸"),
            ]
        ),
        Client(
            name: "Dana Zhumabekova",
            phone: "+7 (707) 123 - 45 - 67",
            initials: "DZ",
            segment: .new,
            visitCount: 1,
            lastVisit: "Sep 6",
            totalSpent: "12 000 ₸",
            averageCheck: "12 000 ₸",
            upcomingVisit: "Sat, Sep 6 · 2:00 PM · Single-tone coloring",
            note: nil,
            visitHistory: [
                ClientVisit(service: "Single-tone coloring", date: "Sep 6", price: "12 000 ₸"),
            ]
        ),
        Client(
            name: "Elena Sokolova",
            phone: "+7 (708) 234 - 56 - 78",
            initials: "ES",
            segment: .regular,
            visitCount: 22,
            lastVisit: "Sep 1",
            totalSpent: "234 000 ₸",
            averageCheck: "10 500 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Manicure", date: "Sep 1", price: "7 000 ₸"),
                ClientVisit(service: "Pedicure", date: "Aug 18", price: "8 000 ₸"),
                ClientVisit(service: "Manicure", date: "Aug 4", price: "7 000 ₸"),
            ]
        ),
        Client(
            name: "Zhanna Karimova",
            phone: "+7 (747) 345 - 67 - 89",
            initials: "ZK",
            segment: .regular,
            visitCount: 6,
            lastVisit: "Aug 25",
            totalSpent: "54 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Haircut", date: "Aug 25", price: "6 000 ₸"),
                ClientVisit(service: "Styling", date: "Aug 1", price: "5 000 ₸"),
            ]
        ),
        Client(
            name: "Zarina Nurlan",
            phone: "+7 (775) 456 - 78 - 90",
            initials: "ZN",
            segment: .longTimeNoSee,
            visitCount: 4,
            lastVisit: "Feb 2",
            totalSpent: "36 000 ₸",
            averageCheck: "9 000 ₸",
            upcomingVisit: nil,
            note: nil,
            visitHistory: [
                ClientVisit(service: "Haircut + styling", date: "Feb 2", price: "9 000 ₸"),
            ]
        ),
    ]

    static var newThisMonthCount: Int {
        all.filter { $0.segment == .new }.count
    }
}
