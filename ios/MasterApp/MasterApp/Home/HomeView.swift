import SwiftUI

/// Main dashboard: today's stats, the newest booking request, and the
/// rest of today's appointments -- or an empty state pointing new
/// masters at their booking link.
struct HomeView: View {
    @EnvironmentObject private var appState: AppState

    private var hasAppointmentsToday: Bool { !appState.todayAppointments.isEmpty }
    private var todayRevenue: Int {
        appState.todayAppointments.reduce(0) { $0 + (Int($1.price.filter(\.isNumber)) ?? 0) }
    }
    private var minutesUntilNext: Int? {
        let now = Date()
        return appState.todayAppointments.compactMap { appointment -> Date? in
            let parts = appointment.time.split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2 else { return nil }
            return BookingCalendar.date(on: now, minute: parts[0] * 60 + parts[1])
        }.filter { $0 > now }.min().map { Int(ceil($0.timeIntervalSince(now) / 60)) }
    }

    var body: some View {
        NavigationStack {
            dashboard
                .background(AppColor.screenBackground.ignoresSafeArea())
                .navigationTitle(Strings.TabBar.home)
                .navigationBarTitleDisplayMode(.inline)
                .toolbarColorScheme(.light, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            appState.go(to: .more)
                        } label: {
                            Image(systemName: "person.crop.circle")
                        }
                        .accessibilityLabel(Strings.TabBar.more)
                    }
                }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private var dashboard: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header

                if hasAppointmentsToday {
                    statsRow
                        .padding(.top, 14)
                }

                if appState.usesBackend {
                    ForEach(appState.pendingBookings) { booking in
                        BookingRequestCard(booking: booking).padding(.top, 16)
                    }
                } else if appState.hasPendingRequest {
                    newRequestCard.padding(.top, 16)
                }

                if hasAppointmentsToday {
                    todaySection
                        .padding(.top, 16)
                } else {
                    emptyState
                        .padding(.top, 16)
                }
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.lg)
        }
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: Strings.Home.addClient, style: .dark) {
                appState.openNewAppointment()
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.top, Spacing.sm)
            .padding(.bottom, Spacing.sm)
            .background(.bar)
        }
        .refreshable { await appState.refreshWorkspace() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 6) {
                Text(Date().formatted(BookingCalendar.formatStyle.weekday(.abbreviated).month(.abbreviated).day()).uppercased())
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.8)
                    .foregroundColor(AppColor.textSecondary)
                Text("\(Strings.Home.greeting), \(appState.usesBackend ? appState.registrationDraft.firstName : HomeMocks.masterFirstName)")
                    .font(.system(size: 27, weight: .bold))
                    .foregroundColor(AppColor.ink)
            }
            Spacer()
        }
    }

    private var statsRow: some View {
        HStack(spacing: 12) {
            Card(radius: Radius.cardLarge, background: AppColor.brand) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.Home.clientsStat.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(.white.opacity(0.75))
                    Text("\(appState.todayAppointments.count)")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(.white)
                    Text(BookingCalendar.money(todayRevenue))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.8))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Card(radius: Radius.cardLarge) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.Home.untilVisitStat.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.textSecondary)
                    Text(minutesUntilNext.map(String.init) ?? "—")
                        .font(.system(size: 32, weight: .bold))
                        .foregroundColor(AppColor.brand)
                    Text(Strings.Home.minutes)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var newRequestCard: some View {
        Card(radius: Radius.cardLarge, background: AppColor.brandTint) {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(Strings.Home.newRequest.uppercased())
                        .font(.system(size: 11, weight: .bold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.brand)
                    Spacer()
                    Text(HomeMocks.newRequestDateTime)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }

                Text(HomeMocks.newRequestClientName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .padding(.top, 9)

                Text(HomeMocks.newRequestService)
                    .font(.system(size: 13))
                    .foregroundColor(AppColor.textSecondary)
                    .padding(.top, 2)

                HStack(spacing: 8) {
                    PrimaryButton(title: Strings.Home.confirm, style: .brand) {
                        appState.hasPendingRequest = false
                        appState.go(to: .schedule)
                    }
                    SecondaryButton(title: Strings.Home.decline) {
                        appState.hasPendingRequest = false
                    }
                }
                .padding(.top, 14)
            }
        }
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(Strings.Home.todayAppointments)
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(AppColor.ink)

            VStack(spacing: 8) {
                ForEach(appState.todayAppointments) { appointment in
                    appointmentRow(appointment)
                }
            }
        }
    }

    private func appointmentRow(_ appointment: TodayAppointment) -> some View {
        Card(radius: Radius.cardSmall, padding: 11) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 12) {
                    Text(appointment.time)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .frame(width: 52, height: 52)
                        .background(AppColor.brandTint)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    VStack(alignment: .leading, spacing: 2) {
                        Text(appointment.name)
                            .font(AppFont.rowTitle)
                            .foregroundColor(AppColor.ink)
                        Text("\(appointment.service) · \(appointment.duration)")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(AppColor.textSecondary)
                    }

                    Spacer()

                    Text(appointment.price)
                        .font(AppFont.rowTitle)
                        .foregroundColor(AppColor.ink)
                }

                if let place = appointment.workplace { Text(place).font(AppFont.body).foregroundColor(AppColor.textSecondary) }
                if let additionalInfo = appointment.additionalInfo {
                    AppointmentAdditionalInfoView(text: additionalInfo)
                }
            }
        }
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(ServicePalette.display(appointment.serviceColor))
                .frame(width: 3)
                .allowsHitTesting(false)
        }
        .clipShape(RoundedRectangle(cornerRadius: Radius.cardSmall, style: .continuous))
        .modifier(AppointmentRowMenu(appointmentID: appointment.id, clientName: appointment.name))
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: Radius.card, style: .continuous)
                .fill(AppColor.placeholderStripeLighter)
                .frame(height: 140)

            Text(Strings.Home.emptyTitle)
                .font(.system(size: 16, weight: .bold))
                .foregroundColor(AppColor.ink)
            Text(Strings.Home.emptySubtitle)
                .font(.system(size: 13))
                .foregroundColor(AppColor.textSecondary)
                .multilineTextAlignment(.center)

            BookingShareButtons()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
    }
}

#Preview {
    HomeView().environmentObject(AppState())
}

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
