import Foundation

/// One row in the "Today's appointments" list on Home.
struct TodayAppointment: Identifiable {
    var id = UUID()
    let time: String
    let name: String
    let service: String
    let duration: String
    let price: String
    let additionalInfo: String?
    var workplace: String? = nil
    var serviceColor: String = "#0F766E"
}

/// Static mock data for the Home screen, matching the prototype's
/// `todayShort` list and the "new request" card. This is placeholder
/// user-generated content (names, notes), not app chrome, so it's
/// Russian text directly rather than routed through the kk/ru/en
/// catalog -- a real master's own data would already be in whatever
/// language they typed it in.
enum HomeMocks {
    static let masterFirstName = "Айгерим"
    static let masterInitials = "АК"
    static let dateLabel = "Чт, 3 сен"

    static let clientsToday = 5
    static let clientsTodayRevenue = "50 000 ₸"
    static let minutesUntilNext = 22

    static let newRequestDateTime = "Сб, 6 сен · 14:00"
    static let newRequestClientName = "Дана Ж."
    static let newRequestService = "Однотонное окрашивание · 2 ч · 12 000 ₸"

    static let todayAppointments: [TodayAppointment] = [
        TodayAppointment(time: "10:00", name: "Айсулу Т.", service: "Окрашивание корней", duration: "1 ч 30 мин", price: "12 000 ₸", additionalInfo: "Пожалуйста, не наносите краску на кожу лба — у меня чувствительная кожа."),
        TodayAppointment(time: "12:30", name: "Гульмира А.", service: "Стрижка и укладка", duration: "1 ч", price: "9 000 ₸", additionalInfo: "Хотелось бы сохранить длину."),
        TodayAppointment(time: "15:00", name: "Елена С.", service: "Маникюр", duration: "45 мин", price: "7 000 ₸", additionalInfo: "У меня небольшая чувствительность кутикулы на правой руке. Пожалуйста, используйте мягкую пилку и не давите сильно возле безымянного пальца."),
        TodayAppointment(time: "18:30", name: "Маржан К.", service: "Брови и ресницы", duration: "30 мин", price: "5 000 ₸", additionalInfo: nil),
    ]
}
