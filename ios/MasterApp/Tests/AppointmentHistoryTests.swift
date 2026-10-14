import Foundation

/// Host-side checks of the appointment history rules, without an iOS simulator.
@main
struct AppointmentHistoryTests {
    static func main() {
        let calendar = BookingCalendar.calendar
        let now = BookingCalendar.date(on: calendar.startOfDay(for: Date()), minute: 720)!
        func booking(daysAgo: Int, minute: Int, price: Int, pending: Bool = false) -> Booking {
            let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
            return Booking(clientName: "Client", clientPhone: "+77000000003", start: BookingCalendar.date(on: day, minute: minute)!,
                services: [BookingService(name: "Cut", minutes: 60, price: price)], note: "", remindClient: false, isPending: pending)
        }
        let done = booking(daysAgo: 0, minute: 600, price: 6000)
        let running = booking(daysAgo: 0, minute: 690, price: 5000)
        let future = booking(daysAgo: -1, minute: 600, price: 5000)
        let pending = booking(daysAgo: 1, minute: 600, price: 5000, pending: true)
        let cancelled = booking(daysAgo: 2, minute: 600, price: 9000)
        let cancelledFuture = booking(daysAgo: -2, minute: 600, price: 9000)
        let older = booking(daysAgo: 10, minute: 600, price: 12000)
        let oldest = booking(daysAgo: 60, minute: 600, price: 15000)
        let all = [done, running, future, pending, cancelled, cancelledFuture, older, oldest]
        let cancelledIDs: Set<UUID> = [cancelled.id, cancelledFuture.id]

        let week = AppointmentHistory.entries(all, cancelled: cancelledIDs, period: .week, now: now)
        assert(week.map(\.id) == [done.id, cancelled.id], "Only finished or cancelled past visits, newest first")
        assert(AppointmentHistory.revenue(week) == 6000, "Cancelled visits do not count as revenue")
        assert(week.filter { AppointmentHistory.matches($0, .cancelled) }.map(\.id) == [cancelled.id])
        assert(week.filter { AppointmentHistory.matches($0, .done) }.map(\.id) == [done.id])

        // A no-show stays in history, leaves revenue, and has its own filter.
        let missed = AppointmentHistory.entries(all, cancelled: cancelledIDs, noShow: [done.id], period: .week, now: now)
        assert(missed.map(\.status) == [.noShow, .cancelled])
        assert(AppointmentHistory.revenue(missed) == 0, "No-shows do not count as revenue")
        assert(missed.filter { AppointmentHistory.matches($0, .noShow) }.map(\.id) == [done.id])
        assert(missed.filter { AppointmentHistory.matches($0, .done) }.isEmpty)

        let month = AppointmentHistory.entries(all, cancelled: cancelledIDs, period: .month, now: now)
        assert(month.map(\.id) == [done.id, cancelled.id, older.id])
        let everything = AppointmentHistory.entries(all, cancelled: cancelledIDs, period: .all, now: now)
        assert(everything.map(\.id) == [done.id, cancelled.id, older.id, oldest.id])
        assert(AppointmentHistory.revenue(everything) == 33000)
        print("AppointmentHistoryTests passed")
    }
}
