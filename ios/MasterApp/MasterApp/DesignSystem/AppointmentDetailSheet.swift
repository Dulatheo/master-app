import SwiftUI

/// Where an appointment stands right now. Drives the status pill, list row
/// styling and the one action the details sheet offers.
enum AppointmentStatus: Equatable {
    case pending, upcoming, done, cancelled, noShow

    var title: String {
        switch self {
        case .pending: return L("bookingPage.pending")
        case .upcoming: return L("appointment.statusUpcoming")
        case .done: return L("appointment.statusDone")
        case .cancelled: return L("appointment.statusCancelled")
        case .noShow: return L("history.statusNoShow")
        }
    }
    var foreground: Color {
        switch self {
        case .pending, .upcoming: return Color(hex: 0x2F6FBF)
        case .done: return AppColor.brandTintText
        case .cancelled: return AppColor.textSecondary
        case .noShow: return Color(hex: 0xB0532F)
        }
    }
    var background: Color {
        switch self {
        case .pending, .upcoming: return Color(hex: 0xE6EFFB)
        case .done: return AppColor.brandTint
        case .cancelled: return Color(hex: 0xF1F3F5)
        case .noShow: return Color(hex: 0xFBEAE3)
        }
    }
    /// Cancelled and missed visits are shown struck through and earn nothing.
    var isOff: Bool { self == .cancelled || self == .noShow }
}

extension AppState {
    func booking(id: UUID) -> Booking? { bookings.first { $0.id == id } }

    func appointmentStatus(_ booking: Booking, now: Date = Date()) -> AppointmentStatus {
        if cancelledAppointmentIDs.contains(booking.id) { return .cancelled }
        if noShowAppointmentIDs.contains(booking.id) { return .noShow }
        if booking.isPending { return .pending }
        return booking.end <= now ? .done : .upcoming
    }
}

/// Status capsule used in lists and in the details sheet header.
struct AppointmentStatusPill: View {
    let status: AppointmentStatus
    var large = false

    var body: some View {
        Text(status.title)
            .font(.system(size: large ? 12 : 10.5, weight: .semibold))
            .foregroundColor(status.foreground)
            .lineLimit(1)
            .padding(.horizontal, large ? 10 : 8)
            .padding(.vertical, large ? 4 : 2)
            .background(Capsule().fill(status.background))
    }
}

/// One row of an appointment list (Home and the Schedule list), as in the
/// design: service stripe, time tile, client and service, price, and a status
/// tag for cancelled / missed / unconfirmed visits. Details live in the sheet.
struct AppointmentRow: View {
    let time: String
    let title: String
    let subtitle: String
    let price: String?
    var color: String = ServicePalette.colors[0]
    var status: AppointmentStatus? = nil
    var isBreak = false

    static let offCard = Color(hex: 0xF7F9F8)
    static let offBorder = Color(hex: 0xD5DDD9)
    static let offStripe = Color(hex: 0xC3CBC7)

    var body: some View {
        let off = status?.isOff ?? false
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 2)
                .fill(off || isBreak ? Self.offStripe : ServicePalette.display(color))
                .frame(width: 4)
                .frame(maxHeight: .infinity)
                .padding(.vertical, 2)
            Text(time)
                .font(.system(size: 12, weight: .bold))
                .strikethrough(off)
                .foregroundColor(off ? AppColor.textMuted : AppColor.ink)
                .frame(width: 50, height: 42)
                .background(AppColor.screenBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .strikethrough(off)
                    .foregroundColor(off ? AppColor.textSecondary : AppColor.ink)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textSecondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 3) {
                if let price {
                    Text(price)
                        .font(.system(size: 12, weight: .semibold))
                        .strikethrough(off)
                        .foregroundColor(AppColor.textSecondary)
                }
                if let status, off || status == .pending { AppointmentStatusPill(status: status) }
            }
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 7)
        .padding(.leading, 10)
        .padding(.trailing, 14)
        .background(off ? Self.offCard : AppColor.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            if off {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Self.offBorder, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
            }
        }
    }
}

/// Tapping the row opens `AppointmentDetailSheet`. Shared by Home, the
/// Schedule list and Appointment history so they all behave the same.
struct AppointmentDetailOnTap: ViewModifier {
    @EnvironmentObject private var appState: AppState
    let bookingID: UUID
    var isEnabled = true
    @State private var isPresented = false

    func body(content: Content) -> some View {
        // Preview mocks have no booking behind them; nothing to show.
        if isEnabled && appState.booking(id: bookingID) != nil {
            content
                .contentShape(Rectangle())
                .onTapGesture { isPresented = true }
                .accessibilityAddTraits(.isButton)
                .sheet(isPresented: $isPresented) {
                    AppointmentDetailSheet(bookingID: bookingID)
                        .environmentObject(appState)
                }
        } else {
            content
        }
    }
}

/// Details of one appointment with the action that fits its status:
/// cancel an upcoming one, mark a finished one as a no-show, restore a
/// cancelled future one, or return a no-show to completed. Each action
/// (except restoring) asks for confirmation, then closes with a banner.
struct AppointmentDetailSheet: View {
    @EnvironmentObject private var appState: AppState
    @Environment(\.dismiss) private var dismiss
    let bookingID: UUID
    @State private var confirming = false
    @State private var saveFailed = false

    private static let label = Color(hex: 0x5B646D)
    private static let divider = Color(hex: 0xE6ECE9)
    private static let warningText = Color(hex: 0xB0532F)
    private static let warningTint = Color(hex: 0xFBEAE3)
    private static let warningFill = Color(hex: 0xD9653B)

    private var locale: Locale {
        let language = LocalizationManager.shared.currentLanguage
        return language == .system ? .current : Locale(identifier: language.rawValue)
    }

    var body: some View {
        Group {
            if let booking = appState.booking(id: bookingID) {
                content(booking, status: appState.appointmentStatus(booking))
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private func content(_ booking: Booking, status: AppointmentStatus) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header(booking, status: status)
                details(booking, status: status).padding(.top, 18)
                if !booking.note.isEmpty {
                    (Text(L("history.detailNote") + " ").fontWeight(.semibold).foregroundColor(AppColor.ink)
                        + Text(booking.note).foregroundColor(Self.label))
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .padding(.top, 12)
                }
                actions(booking, status: status).padding(.top, 18)
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .background(Color.white.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.2), value: confirming)
    }

    private func header(_ booking: Booking, status: AppointmentStatus) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(booking.clientName)
                    .font(.system(size: 21, weight: .bold))
                    .tracking(-0.2)
                    .foregroundColor(AppColor.ink)
                if !booking.clientPhone.isEmpty {
                    Text(ContactPhoneFormat.format(booking.clientPhone))
                        .font(.system(size: 13))
                        .foregroundColor(AppColor.textMuted)
                }
            }
            Spacer(minLength: 0)
            AppointmentStatusPill(status: status, large: true)
        }
    }

    private func details(_ booking: Booking, status: AppointmentStatus) -> some View {
        let style = BookingCalendar.formatStyle.locale(locale)
        let day = "\(booking.start.formatted(style.day().month(.abbreviated))), \(booking.start.formatted(style.weekday(.wide)))"
        let time = "\(BookingCalendar.time(booking.start)) – \(BookingCalendar.time(booking.end)) · \(Strings.Common.duration(booking.minutes))"
        return VStack(spacing: 0) {
            detailRow(L("history.detailService")) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                        .frame(width: 8, height: 8)
                    Text(booking.serviceNames).multilineTextAlignment(.trailing)
                }
            }
            divider
            detailRow(L("history.detailDate")) { Text(day) }
            divider
            detailRow(L("history.detailTime")) { Text(time) }
            divider
            if let place = booking.workplace?.label {
                detailRow(L("history.detailAddress")) { Text(place).multilineTextAlignment(.trailing) }
                divider
            }
            detailRow(L("history.detailPrice")) {
                Text(BookingCalendar.money(booking.price)).fontWeight(.bold).strikethrough(status.isOff)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AppColor.screenBackground))
    }

    private var divider: some View { Rectangle().fill(Self.divider).frame(height: 1) }

    private func detailRow<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundColor(Self.label)
            Spacer(minLength: 0)
            value().fontWeight(.semibold).foregroundColor(AppColor.ink)
        }
        .font(.system(size: 13.5))
        .padding(.vertical, 11)
    }

    @ViewBuilder private func actions(_ booking: Booking, status: AppointmentStatus) -> some View {
        switch status {
        case .pending, .upcoming:
            if confirming {
                confirmation(L("appointment.cancelConfirm"), yes: L("appointment.cancelYes")) {
                    await appState.cancelSavedAppointment(id: booking.id) // Shows its own banner.
                }
            } else {
                actionButton(L("appointment.cancel"), foreground: Self.warningText, background: Self.warningTint) { confirming = true }
            }
        case .done:
            if confirming {
                confirmation(L("appointment.noShowConfirm"), yes: L("history.noShowYes")) {
                    let saved = await appState.setNoShow(id: booking.id, true)
                    if saved { SuccessBanner.show(L("banner.noShowMarked")) }
                    return saved
                }
            } else {
                VStack(spacing: 8) {
                    hint(L("appointment.noShowHint"))
                    actionButton(L("history.markNoShow"), foreground: Self.warningText, background: Self.warningTint) { confirming = true }
                }
            }
        case .cancelled where booking.start > Date():
            actionButton(L("appointment.restore"), foreground: AppColor.brandTintText, background: AppColor.brandTint) {
                run {
                    let saved = await appState.restoreAppointment(id: booking.id)
                    if saved { SuccessBanner.show(L("banner.appointmentRestored")) }
                    return saved
                }
            }
        case .noShow:
            actionButton(L("appointment.restoreDone"), foreground: AppColor.brandTintText, background: AppColor.brandTint) {
                run {
                    let saved = await appState.setNoShow(id: booking.id, false)
                    if saved { SuccessBanner.show(L("banner.statusChanged")) }
                    return saved
                }
            }
        case .cancelled:
            EmptyView()
        }
    }

    private func confirmation(_ text: String, yes: String, action: @escaping () async -> Bool) -> some View {
        VStack(spacing: 8) {
            Text(text)
                .font(.system(size: 13))
                .foregroundColor(Self.label)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            HStack(spacing: 8) {
                actionButton(L("appointment.back"), foreground: Self.label, background: AppColor.screenBackground) { confirming = false }
                actionButton(yes, foreground: .white, background: Self.warningFill) { run(action) }
            }
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundColor(AppColor.textMuted)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func actionButton(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(background))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(appState.isBusy)
    }

    /// Runs a save; success closes the sheet, failure shows the error.
    private func run(_ action: @escaping () async -> Bool) {
        Task {
            if await action() { confirming = false; dismiss() } else { saveFailed = true }
        }
    }
}
