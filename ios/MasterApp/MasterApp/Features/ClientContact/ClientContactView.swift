import SwiftUI

/// Booking settings → "Write to the master" in reminders: whether the clients' WhatsApp reminders
/// get the button, and the number it opens. The switch saves at once, like the booking toggles
/// above it; the number has its own save. Android has the same (`ClientContactSection.kt`).
@MainActor
final class ClientContactViewModel: ObservableObject {
    /// The national part, formatted as it is typed: `(XXX) XXX - XX - XX`.
    @Published var phoneText = ""
    @Published private(set) var saved: ClientContact?
    private let repository: ClientContactRepository
    private unowned let requests: RequestCoordinator

    init(repository: ClientContactRepository, requests: RequestCoordinator) {
        self.repository = repository
        self.requests = requests
    }

    var enabled: Bool { saved?.enabled ?? false }
    var digits: String { String(Client.phoneDigits(phoneText).prefix(10)) }
    /// A complete number that differs from the saved one.
    var phoneChanged: Bool { digits.count == 10 && "+7" + digits != saved?.phone }

    func load() async {
        guard let loaded = try? await repository.load() else { return }
        apply(loaded)
    }

    /// Turns the button on or off with the saved number. False when the save failed; the error is in the shared alert.
    func setEnabled(_ on: Bool) async -> Bool {
        guard let saved else { return false }
        return await save(ClientContact(enabled: on, phone: saved.phone))
    }

    func savePhone() async -> Bool {
        guard let saved, phoneChanged else { return false }
        return await save(ClientContact(enabled: saved.enabled, phone: "+7" + digits))
    }

    private func save(_ contact: ClientContact) async -> Bool {
        await requests.write { self.apply(try await self.repository.save(contact)) }
    }

    private func apply(_ contact: ClientContact) {
        saved = contact
        // Only Kazakhstan numbers here: "+7" and ten digits.
        let national = Client.phoneDigits(contact.phone)
        phoneText = PhoneEntryStepView.formatKazakhPhone(digits: String(national.dropFirst(national.count == 11 ? 1 : 0).prefix(10)))
    }
}

struct ClientContactSection: View {
    @StateObject private var viewModel: ClientContactViewModel
    /// The session that runs the saves: `isBusy` and `lastError` only, as in `BookingSettingsView`.
    @ObservedObject var session: AuthSession
    /// Reminders are Premium: without it turning the button on calls [onLocked] (the paywall). The switch
    /// still shows the saved state and can always be turned off: the link works while it is on.
    @ObservedObject var subscription: SubscriptionStore
    let onLocked: () -> Void
    @State private var saveFailed = false

    init(repository: ClientContactRepository, session: AuthSession, subscription: SubscriptionStore, onLocked: @escaping () -> Void) {
        _viewModel = StateObject(wrappedValue: ClientContactViewModel(repository: repository, requests: session))
        self.session = session
        self.subscription = subscription
        self.onLocked = onLocked
    }


    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Toggle(isOn: Binding(
                    get: { viewModel.enabled },
                    set: { on in
                        if on && subscription.isLocked { onLocked(); return }
                        Task { if !(await viewModel.setEnabled(on)) { saveFailed = true } }
                    }
                )) {
                    HStack(spacing: 8) {
                        Text(Strings.ClientContact.toggle)
                        if subscription.isLocked { PremiumBadge() }
                    }
                }
                .disabled(session.isBusy || viewModel.saved == nil)
                .accessibilityLabel(subscription.isLocked ? Strings.ClientContact.toggle + ", " + Strings.Subscription.premiumBadge : Strings.ClientContact.toggle)
                .accessibilityIdentifier("client-contact-toggle")
                Text(Strings.ClientContact.hint)
                    .font(AppFont.bodySmall)
                    .foregroundColor(AppColor.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if viewModel.enabled {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Strings.ClientContact.phoneLabel)
                        .font(.system(size: 12.5, weight: .semibold)).foregroundColor(AppColor.textSecondary)
                    HStack(spacing: 8) {
                        Text(Strings.Auth.phoneCountryCode).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
                        TextField("", text: $viewModel.phoneText, prompt: Text(Strings.Auth.phonePlaceholder).foregroundColor(AppColor.textMuted))
                            .keyboardType(.numberPad)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundColor(AppColor.ink)
                            .accessibilityIdentifier("client-contact-phone")
                            .onChange(of: viewModel.phoneText) { value in
                                let formatted = PhoneEntryStepView.formatKazakhPhone(digits: String(value.filter(\.isNumber).prefix(10)))
                                if formatted != value { viewModel.phoneText = formatted }
                            }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(AppColor.screenBackground))
                    Text(Strings.ClientContact.phoneHint)
                        .font(AppFont.bodySmall)
                        .foregroundColor(AppColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if viewModel.phoneChanged {
                        PrimaryButton(title: Strings.ClientContact.savePhone, style: session.isBusy ? .disabled : .brand) {
                            Task {
                                if await viewModel.savePhone() { SuccessBanner.show(Strings.ClientContact.saved) } else { saveFailed = true }
                            }
                        }
                    }
                }
            }
        }
        .task { await viewModel.load() }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }
}
