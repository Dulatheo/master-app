import SwiftUI

/// Shared by Home and Notifications; both actions update the same server record.
struct BookingRequestCard: View {
    @EnvironmentObject private var appState: AppState
    let booking: Booking
    @State private var confirmCancellation = false
    @State private var failed = false
    var body: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("bookingPage.pending")).font(.caption.bold()).foregroundColor(AppColor.brand)
                Text(booking.clientName).font(AppFont.cardTitle)
                Text(BookingCalendar.display(booking.start, date: .abbreviated, time: .shortened)).font(AppFont.rowTitle)
                Text(booking.serviceNames).font(AppFont.body)
                if let place = booking.workplace { Text(place.label).font(AppFont.body).foregroundColor(AppColor.textSecondary) }
                Text("\(Strings.Common.minutesShort(booking.minutes)) · \(BookingCalendar.money(booking.price))")
                    .font(.caption).foregroundColor(AppColor.textSecondary)
                Text(booking.clientPhone).font(.caption).textSelection(.enabled)
                if !booking.note.isEmpty { AppointmentAdditionalInfoView(text: booking.note) }
                HStack(spacing: 8) {
                    PrimaryButton(title: Strings.Home.confirm, style: .brand) {
                        Task { failed = !(await appState.confirmBookingRequest(id: booking.id)) }
                    }.disabled(appState.isBusy || booking.start <= Date())
                    SecondaryButton(title: L("bookingPage.cancelRequest")) { confirmCancellation = true }
                        .disabled(appState.isBusy)
                }
                if booking.start <= Date() {
                    Text(L("bookingPage.pastRequest")).font(.caption).foregroundColor(AppColor.textSecondary)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .alert(L("bookingPage.cancelQuestion"), isPresented: $confirmCancellation) {
            Button(L("bookingPage.cancelRequest"), role: .destructive) {
                Task { failed = !(await appState.cancelSavedAppointment(id: booking.id)) }
            }
            Button(Strings.Registration.cancel, role: .cancel) {}
        }
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }
}
