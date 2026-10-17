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

    private func visitDuration(_ minutes: Int) -> String {
        func unit(_ value: Int, _ prefix: String) -> String {
            let suffix = value % 100 >= 11 && value % 100 <= 14 ? "Many"
                : value % 10 == 1 ? "One" : (2...4).contains(value % 10) ? "Few" : "Many"
            // English uses the singular only for exactly one.
            let language = LocalizationManager.shared.currentLanguage
            let code = language == .system ? Locale.current.languageCode : language.rawValue
            return "\(value) " + L(prefix + (code == "en" ? (value == 1 ? "One" : "Many") : suffix))
        }
        var parts: [String] = []
        if minutes >= 60 { parts.append(unit(minutes / 60, "home.durationHour")) }
        if minutes % 60 > 0 || parts.isEmpty { parts.append(unit(minutes % 60, "home.durationMinute")) }
        return parts.joined(separator: " ")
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
                    if !appState.pendingBookings.isEmpty {
                        PendingRequestsSection(requests: appState.pendingBookings)
                            .padding(.horizontal, -Spacing.lg) // Cards scroll edge to edge.
                            .padding(.top, 16)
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
        HomeStatsLayout(spacing: 12) {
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
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }

            Card(radius: Radius.cardLarge) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(Strings.Home.untilVisitStat.uppercased())
                        .font(.system(size: 10.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundColor(AppColor.textSecondary)
                    Text(minutesUntilNext.map(visitDuration) ?? "—")
                        .font(.system(size: 24, weight: .bold))
                        .foregroundColor(AppColor.brand)
                        .lineLimit(2)
                        .minimumScaleFactor(0.6)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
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

            VStack(spacing: 6) {
                ForEach(appState.todayAppointments) { appointment in
                    appointmentRow(appointment)
                }
            }
        }
    }

    private func appointmentRow(_ appointment: TodayAppointment) -> some View {
        AppointmentRow(time: appointment.time, title: appointment.name,
                       subtitle: "\(appointment.service) · \(appointment.duration)", price: appointment.price,
                       color: appointment.serviceColor)
            .modifier(AppointmentDetailOnTap(bookingID: appointment.id))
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

/// Measure both cards at half the available width, then use the taller height.
private struct HomeStatsLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        let gaps = spacing * CGFloat(subviews.count - 1)
        let idealWidth = subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let width = proposal.width ?? (idealWidth * CGFloat(subviews.count) + gaps)
        let cardWidth = max(0, (width - gaps) / CGFloat(subviews.count))
        let height = subviews.map {
            $0.sizeThatFits(ProposedViewSize(width: cardWidth, height: nil)).height
        }.max() ?? 0
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        let width = max(0, (bounds.width - spacing * CGFloat(subviews.count - 1)) / CGFloat(subviews.count))
        for (index, subview) in subviews.enumerated() {
            subview.place(
                at: CGPoint(x: bounds.minX + CGFloat(index) * (width + spacing), y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: width, height: bounds.height)
            )
        }
    }
}
