import SwiftUI

/// "Ожидает подтверждения" on Home (design "Pending Requests"): a count badge and
/// request cards that page horizontally. Confirm / Decline act at once and show
/// the top success banner. Decline asks for confirmation first. Laid out edge to edge; the caller removes its padding.
struct PendingRequestsSection: View {
    @EnvironmentObject private var dependencies: AppDependencies
    let requests: [Booking]
    @State private var page = 0
    @State private var opened: Booking?
    @State private var viewport: CGFloat = UIScreen.main.bounds.width
    @State private var stripHeight: CGFloat = 0
    /// Springs back even when Home's vertical scroll takes the touch over
    /// mid-drag (no `onEnded` then); an instant reset made the cards jump.
    @GestureState(resetTransaction: Transaction(animation: PendingRequestsSection.settle)) private var drag: CGFloat = 0
    private static let settle = Animation.spring(response: 0.35, dampingFraction: 0.86)

    private static let gap: CGFloat = 10
    private static let inset: CGFloat = 20

    /// Several cards peek at the next one; a single card spans the width.
    private var cardWidth: CGFloat {
        requests.count > 1 ? min(300, viewport - 60) : viewport - Self.inset * 2
    }
    private var step: CGFloat { cardWidth + Self.gap }
    private var maxOffset: CGFloat {
        let content = Self.inset * 2 + CGFloat(requests.count) * cardWidth + CGFloat(max(0, requests.count - 1)) * Self.gap
        return max(0, content - viewport)
    }
    /// Center-snapped like the design: middle cards sit centered with both
    /// neighbours peeking; the first and last stay against their edges.
    private var offset: CGFloat {
        let centered = Self.inset + CGFloat(page) * step + cardWidth / 2 - viewport / 2
        return min(max(centered, 0), maxOffset)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("bookingPage.pending"))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AppColor.ink)
                Text("\(requests.count)")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 20)
                    .background(Capsule().fill(Color(hex: 0xF0A23B)))
                Spacer(minLength: 8)
                if requests.count > 1 {
                    Text(L("home.swipeHint"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColor.textSecondary)
                }
            }
            .padding(.horizontal, Self.inset)

            // The strip is wider than the screen, so it sits in an overlay: the
            // screen keeps its width and the strip only reports its height.
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: stripHeight)
                .background(GeometryReader { proxy in
                    Color.clear
                        .onAppear { viewport = proxy.size.width }
                        .onChange(of: proxy.size.width) { viewport = $0 }
                })
                .overlay(alignment: .topLeading) {
                    HStack(alignment: .top, spacing: Self.gap) {
                        ForEach(requests) { booking in
                            PendingRequestCard(booking: booking) { opened = booking }
                                .frame(width: cardWidth)
                                .frame(maxHeight: .infinity)
                        }
                    }
                    .fixedSize()
                    .padding(.horizontal, Self.inset)
                    .padding(.bottom, 4)
                    .background(GeometryReader { proxy in
                        Color.clear
                            .onAppear { stripHeight = proxy.size.height }
                            .onChange(of: proxy.size.height) { stripHeight = $0 }
                    })
                    .offset(x: -offset + drag)
                }
                .contentShape(Rectangle())
                .simultaneousGesture(paging)
        }
        .onChange(of: requests.count) { count in withAnimation(Self.settle) { page = min(page, max(0, count - 1)) } }
        .sheet(item: $opened) { booking in
            PendingRequestSheet(booking: booking).appEnvironment(dependencies)
        }
    }

    /// Page-by-page swiping; vertical drags keep scrolling Home.
    private var paging: some Gesture {
        DragGesture(minimumDistance: 12)
            .updating($drag) { value, state, _ in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let proposed = offset - value.translation.width
                // Rubber-band past the first and last card.
                state = proposed < 0 || proposed > maxOffset ? value.translation.width / 3 : value.translation.width
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                let travel = value.predictedEndTranslation.width
                // Page and drag reset move in one animation, so the whole strip glides together.
                withAnimation(Self.settle) {
                    if travel < -step / 3 { page = min(page + 1, requests.count - 1) }
                    else if travel > step / 3 { page = max(page - 1, 0) }
                }
            }
    }
}

private struct PendingRequestCard: View {
    @EnvironmentObject private var bookings: BookingsStore
    @EnvironmentObject private var bookingRequests: BookingRequestsStore
    @EnvironmentObject private var session: AuthSession
    let booking: Booking
    let open: () -> Void
    @State private var failed = false
    @State private var confirmDecline = false

    static let label = Color(hex: 0x5B646D)
    static let faint = Color(hex: 0x9AA2AA)

    private var color: Color { ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]) }
    private var isPast: Bool { booking.start <= Date() }

    /// Name and "5 мин назад", the service, then when and how long. The phone and
    /// the client's note are in the sheet a tap opens.
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(booking.clientName)
                        .font(.system(size: 15.5, weight: .bold))
                        .foregroundColor(AppColor.ink)
                    HStack(spacing: 6) {
                        Circle().fill(color).frame(width: 8, height: 8)
                        Text(booking.serviceNames)
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Self.label)
                    .padding(.top, 3)
                    Text("\(Self.when(booking.start)) · \(Strings.Common.duration(booking.minutes))")
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(AppColor.ink)
                        .padding(.top, 2)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                if let ago = Self.ago(booking.createdAt) {
                    Text(ago)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(Self.faint)
                        .fixedSize()
                        .padding(.top, 3)
                }
            }

            HStack(spacing: 8) {
                pill(Strings.Home.confirm, weight: .semibold, foreground: .white, background: AppColor.brand) {
                    Task { failed = !(await bookingRequests.confirm(booking.id)) }
                }
                .disabled(session.isBusy || isPast)
                .opacity(isPast ? 0.5 : 1)
                pill(Strings.Home.decline, weight: .medium, foreground: Self.label, background: AppColor.screenBackground) {
                    confirmDecline = true
                }
                .disabled(session.isBusy)
            }
            if isPast {
                Text(L("bookingPage.pastRequest"))
                    .font(.system(size: 11.5))
                    .foregroundColor(AppColor.textMuted)
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(AppColor.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Color(hex: 0xF6DCB3), lineWidth: 1.5))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture(perform: open)
        .accessibilityAction(named: L("request.pendingStatus"), open)
        .alert(String(format: L("request.declineConfirm"), booking.clientName), isPresented: $confirmDecline) {
            Button(L("registration.cancel"), role: .cancel) {}
            Button(Strings.Home.decline, role: .destructive) {
                Task { failed = !(await bookings.cancelSavedAppointment(id: booking.id, banner: L("banner.requestDeclined"))) }
            }
        }
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }

    private func pill(_ title: String, weight: Font.Weight, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: weight))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Capsule().fill(background))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    /// "+7 701 482 15 60" as in the design; other numbers stay as entered.
    static func phone(_ value: String) -> String {
        let digits = Array(Client.phoneDigits(value))
        guard digits.count == 11, digits[0] == "7" else { return value }
        let s = String(digits)
        func part(_ from: Int, _ to: Int) -> String { String(s[s.index(s.startIndex, offsetBy: from)..<s.index(s.startIndex, offsetBy: to)]) }
        return "+7 \(part(1, 4)) \(part(4, 7)) \(part(7, 9)) \(part(9, 11))"
    }

    /// "сб 6 сент, 14:00".
    static func when(_ date: Date) -> String {
        let language = LocalizationManager.shared.currentLanguage
        let locale = language == .system ? Locale.current : Locale(identifier: language.rawValue)
        let style = BookingCalendar.formatStyle.locale(locale)
        let trim: (String) -> String = { $0.replacingOccurrences(of: ".", with: "") }
        let weekday = trim(date.formatted(style.weekday(.abbreviated))).lowercased()
        let day = date.formatted(style.day())
        let month = trim(date.formatted(style.month(.abbreviated)))
        return "\(weekday) \(day) \(month), \(BookingCalendar.time(date))"
    }

    /// "5 мин назад", "2 ч назад", "3 дн назад".
    static func ago(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return L("request.agoNow") }
        if minutes < 60 { return String(format: L("request.agoMinutes"), minutes) }
        if minutes < 24 * 60 { return String(format: L("request.agoHours"), minutes / 60) }
        return String(format: L("request.agoDays"), minutes / (24 * 60))
    }
}

/// Everything about a request (design: tap on a request card): phone to call,
/// how long ago it came, service, time, price and the client's note, with the
/// same Confirm / Decline. Closes after either action; the banner reports it.
private struct PendingRequestSheet: View {
    @EnvironmentObject private var bookings: BookingsStore
    @EnvironmentObject private var bookingRequests: BookingRequestsStore
    @EnvironmentObject private var session: AuthSession
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let booking: Booking
    @State private var failed = false
    @State private var confirmDecline = false

    private static let label = PendingRequestCard.label
    private static let divider = Color(hex: 0xE6ECE9)
    private static let pendingFill = Color(hex: 0xFDF1DE)
    private static let pendingText = Color(hex: 0xA8691A)

    private var isPast: Bool { booking.start <= Date() }
    /// Older servers send only the combined note; it still holds the client's text.
    private var clientNote: String { booking.customerNote.isEmpty ? booking.note : booking.customerNote }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(booking.clientName)
                            .font(.system(size: 21, weight: .bold))
                            .tracking(-0.2)
                            .foregroundColor(AppColor.ink)
                        if !booking.clientPhone.isEmpty, let call = URL(string: "tel:+" + Client.phoneDigits(booking.clientPhone)) {
                            Button(PendingRequestCard.phone(booking.clientPhone)) { openURL(call) }
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(AppColor.brand)
                                .buttonStyle(.plain)
                        }
                    }
                    Spacer(minLength: 0)
                    Text(PendingRequestCard.ago(booking.createdAt).map { String(format: L("request.pendingAgo"), $0) } ?? L("request.pendingStatus"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(Self.pendingText)
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
                        .background(Capsule().fill(Self.pendingFill))
                        .fixedSize()
                }

                VStack(spacing: 0) {
                    row(L("history.detailService")) {
                        HStack(spacing: 7) {
                            Circle()
                                .fill(ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]))
                                .frame(width: 8, height: 8)
                            Text(booking.serviceNames).multilineTextAlignment(.trailing)
                        }
                    }
                    divider
                    row(L("request.when")) { Text(PendingRequestCard.when(booking.start)) }
                    divider
                    row(L("request.duration")) { Text(Strings.Common.duration(booking.minutes)) }
                    divider
                    if let place = booking.workplace?.label {
                        row(L("history.detailAddress")) { Text(place).multilineTextAlignment(.trailing) }
                        divider
                    }
                    row(L("history.detailPrice")) { Text(BookingCalendar.money(booking.price)).fontWeight(.bold) }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(AppColor.screenBackground))
                .padding(.top, 18)

                if !clientNote.isEmpty {
                    (Text(L("request.fromClient") + " ").fontWeight(.semibold).foregroundColor(AppColor.ink)
                        + Text(clientNote).foregroundColor(Self.label))
                        .font(.system(size: 13))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 11)
                        .padding(.horizontal, 14)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(AppColor.screenBackground))
                        .padding(.top, 12)
                }

                HStack(spacing: 8) {
                    button(Strings.Home.confirm, weight: .bold, foreground: .white, background: AppColor.brand) {
                        await bookingRequests.confirm(booking.id)
                    }
                    .disabled(session.isBusy || isPast)
                    .opacity(isPast ? 0.5 : 1)
                    button(Strings.Home.decline, weight: .semibold, foreground: Self.label, background: AppColor.screenBackground) {
                        confirmDecline = true
                    }
                    .disabled(session.isBusy)
                }
                .padding(.top, 18)
                if isPast {
                    Text(L("bookingPage.pastRequest"))
                        .font(.system(size: 12))
                        .foregroundColor(AppColor.textMuted)
                        .padding(.top, 8)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 26)
            .padding(.bottom, 24)
        }
        .background(Color.white.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .alert(String(format: L("request.declineConfirm"), booking.clientName), isPresented: $confirmDecline) {
            Button(L("registration.cancel"), role: .cancel) {}
            Button(Strings.Home.decline, role: .destructive) {
                Task {
                    if await bookings.cancelSavedAppointment(id: booking.id, banner: L("banner.requestDeclined")) { dismiss() }
                    else { failed = true }
                }
            }
        }
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }

    private var divider: some View { Rectangle().fill(Self.divider).frame(height: 1) }

    private func row<Value: View>(_ title: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(title).foregroundColor(Self.label)
            Spacer(minLength: 0)
            value().fontWeight(.semibold).foregroundColor(AppColor.ink)
        }
        .font(.system(size: 13.5))
        .padding(.vertical, 11)
    }

    private func button(_ title: String, weight: Font.Weight, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14.5, weight: weight))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Capsule().fill(background))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func button(_ title: String, weight: Font.Weight, foreground: Color, background: Color, action: @escaping () async -> Bool) -> some View {
        button(title, weight: weight, foreground: foreground, background: background) {
            Task {
                if await action() { dismiss() } else { failed = true }
            }
        }
    }
}
