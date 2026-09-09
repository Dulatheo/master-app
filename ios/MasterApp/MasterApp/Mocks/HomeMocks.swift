import Foundation

/// One row in the "Today's appointments" list on Home.
///
/// **Data residency:** `name` (the client's) and `additionalInfo` (a
/// free-text note from the client, which can touch on health -- see the
/// prototype's own allergy/sensitivity examples below) are Kazakhstani
/// personal data and need to come from a KZ-hosted store per Kazakhstan's
/// Personal Data Law (No. 94-V). `time`/`service`/`duration`/`price` are
/// plain booking/business data.
struct TodayAppointment: Identifiable {
    let id = UUID()
    let time: String
    let name: String
    let service: String
    let duration: String
    let price: String
    let additionalInfo: String?
}

/// Static mock data for the Home screen, matching the prototype's
/// `todayShort` list and the "new request" card.
enum HomeMocks {
    static let masterFirstName = "Aigerim"
    static let masterInitials = "AK"
    static let dateLabel = "Thu, Sep 3"

    static let clientsToday = 5
    static let clientsTodayRevenue = "50 000 ₸"
    static let minutesUntilNext = 22

    static let newRequestDateTime = "Sat, Sep 6 · 2:00 PM"
    static let newRequestClientName = "Dana Zh."
    static let newRequestService = "Single-tone coloring · 2 h · 12 000 ₸"

    static let todayAppointments: [TodayAppointment] = [
        TodayAppointment(time: "10:00", name: "Aisulu T.", service: "Root coloring", duration: "1 h 30 min", price: "12 000 ₸", additionalInfo: "Please avoid getting color on the forehead — I have sensitive skin."),
        TodayAppointment(time: "12:30", name: "Gulmira A.", service: "Haircut + styling", duration: "1 h", price: "9 000 ₸", additionalInfo: "I would like to keep the length."),
        TodayAppointment(time: "15:00", name: "Elena S.", service: "Manicure", duration: "45 min", price: "7 000 ₸", additionalInfo: "I have a small cuticle sensitivity on my right hand. Please use a gentle file and avoid strong pressure around the ring finger. I have a small cuticle sensitivity on my right hand. Please use a gentle file and avoid strong pressure around the ring finger."),
        TodayAppointment(time: "18:30", name: "Marzhan K.", service: "Brows & lashes", duration: "30 min", price: "5 000 ₸", additionalInfo: nil),
    ]
}
