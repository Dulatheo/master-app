import SwiftUI

/// "Ожидает подтверждения" on Home (design "Pending Requests"): a count badge and
/// request cards that page horizontally. Confirm / Decline act at once and show
/// the top success banner. Laid out edge to edge; the caller removes its padding.
struct PendingRequestsSection: View {
    let requests: [Booking]
    @State private var page = 0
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
                            PendingRequestCard(booking: booking)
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
    @EnvironmentObject private var appState: AppState
    let booking: Booking
    @State private var failed = false
    @Environment(\.openURL) private var openURL

    private static let label = Color(hex: 0x5B646D)

    private var color: Color { ServicePalette.display(booking.services.first?.resolvedColor ?? ServicePalette.colors[0]) }
    private var isPast: Bool { booking.start <= Date() }
    /// Older servers send only the combined note; it still holds the client's text.
    private var clientNote: String { booking.customerNote.isEmpty ? booking.note : booking.customerNote }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Circle().fill(color).frame(width: 8, height: 8)
                    Text(booking.serviceNames).lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(AppColor.ink)
                .padding(.vertical, 4)
                .padding(.leading, 8)
                .padding(.trailing, 10)
                .background(Capsule().fill(color.opacity(0.14)))
                Spacer(minLength: 0)
                if let ago = Self.ago(booking.createdAt) {
                    Text(ago)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(AppColor.textMuted)
                        .fixedSize()
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(booking.clientName)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .lineLimit(1)
                if let call = URL(string: "tel:+" + Client.phoneDigits(booking.clientPhone)), !booking.clientPhone.isEmpty {
                    // Plain text + tap instead of `Link`: a Link is a separate control that
                    // lags behind (and briefly drifts from) the card while the strip pages.
                    Text(Self.phone(booking.clientPhone))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(AppColor.brand)
                        .onTapGesture { openURL(call) }
                        .accessibilityAddTraits(.isLink)
                }
            }

            HStack(spacing: 8) {
                Text("\(Self.when(booking.start)) · \(Strings.Common.duration(booking.minutes))")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(Self.label)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(BookingCalendar.money(booking.price))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(AppColor.ink)
                    .fixedSize()
            }

            if !clientNote.isEmpty {
                (Text(L("request.fromClient") + " ").fontWeight(.semibold).foregroundColor(AppColor.ink)
                    + Text(clientNote).foregroundColor(Self.label))
                    .font(.system(size: 12.5))
                    .lineSpacing(2.5)
                    .lineLimit(2)
                    .padding(.vertical, 9)
                    .padding(.horizontal, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppColor.screenBackground))
            }

            HStack(spacing: 8) {
                pill(Strings.Home.confirm, weight: .semibold, foreground: .white, background: AppColor.brand) {
                    Task { failed = !(await appState.confirmBookingRequest(id: booking.id)) }
                }
                .disabled(appState.isBusy || isPast)
                .opacity(isPast ? 0.5 : 1)
                pill(Strings.Home.decline, weight: .medium, foreground: Self.label, background: AppColor.screenBackground) {
                    Task { failed = !(await appState.cancelSavedAppointment(id: booking.id, banner: L("banner.requestDeclined"))) }
                }
                .disabled(appState.isBusy)
            }
            if isPast {
                Text(L("bookingPage.pastRequest"))
                    .font(.system(size: 11.5))
                    .foregroundColor(AppColor.textMuted)
            }
        }
        .padding(.top, 15)
        .padding(.horizontal, 16)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color(hex: 0xF6DCB3), lineWidth: 1.5))
        .alert(L("backend.errorTitle"), isPresented: $failed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private func pill(_ title: String, weight: Font.Weight, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: weight))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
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
