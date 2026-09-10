import Foundation

/// One bookable time slot in the New Appointment time grid. Static
/// regardless of the selected date -- a real app would compute
/// availability per day; this mock keeps the same pattern of open/taken
/// slots every time to keep the screen simple to reason about.
struct TimeSlot: Identifiable {
    let id = UUID()
    let time: String
    let isAvailable: Bool
}

enum NewAppointmentMocks {
    static let services = [
        MockService(name: "Manicure", duration: "45 min", price: "7 000 ₸"),
        MockService(name: "Gel removal", duration: "30 min", price: "2 000 ₸"),
        MockService(name: "Haircut + styling", duration: "1 h", price: "9 000 ₸"),
        MockService(name: "Root coloring", duration: "1 h 30 min", price: "12 000 ₸"),
        MockService(name: "Brows & lashes", duration: "30 min", price: "5 000 ₸"),
    ]
    static let timeSlots: [TimeSlot] = [
        TimeSlot(time: "09:00", isAvailable: true),
        TimeSlot(time: "10:00", isAvailable: false),
        TimeSlot(time: "11:00", isAvailable: false),
        TimeSlot(time: "12:00", isAvailable: true),
        TimeSlot(time: "13:00", isAvailable: true),
        TimeSlot(time: "14:00", isAvailable: true),
        TimeSlot(time: "15:00", isAvailable: true),
        TimeSlot(time: "16:00", isAvailable: false),
        TimeSlot(time: "17:00", isAvailable: true),
    ]
}
