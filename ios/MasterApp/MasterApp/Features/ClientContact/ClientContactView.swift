import SwiftUI

/// More → "Message me" button: whether the clients' WhatsApp reminders get a "Write to the master"
/// button, and the number it opens. The server keeps both; the button's link follows a later change.
@MainActor
final class ClientContactViewModel: ObservableObject {
    @Published var enabled = false
    /// The national part, formatted as it is typed: `(XXX) XXX - XX - XX`.
    @Published var phoneText = ""
    @Published private(set) var saved: ClientContact?
    private let repository: ClientContactRepository
    private unowned let requests: RequestCoordinator

    init(repository: ClientContactRepository, requests: RequestCoordinator) {
        self.repository = repository
        self.requests = requests
    }

    var digits: String { String(Client.phoneDigits(phoneText).prefix(10)) }
    /// What a save sends; nil while the number is incomplete.
    var edited: ClientContact? { digits.count == 10 ? ClientContact(enabled: enabled, phone: "+7" + digits) : nil }
    var canSave: Bool { saved != nil && edited != nil && edited != saved && !requests.isBusy }

    func load() async {
        guard let loaded = try? await repository.load() else { return }
        apply(loaded)
    }

    /// False when the save failed; the error is in the shared alert.
    func save() async -> Bool {
        guard let edited else { return false }
        return await requests.write { self.apply(try await self.repository.save(edited)) }
    }

    private func apply(_ contact: ClientContact) {
        saved = contact
        enabled = contact.enabled
        // Only Kazakhstan numbers here: "+7" and ten digits.
        let national = Client.phoneDigits(contact.phone)
        phoneText = PhoneEntryStepView.formatKazakhPhone(digits: String(national.dropFirst(national.count == 11 ? 1 : 0).prefix(10)))
    }
}

struct ClientContactView: View {
    @EnvironmentObject private var session: AuthSession
    @StateObject private var viewModel: ClientContactViewModel
    @State private var saveFailed = false

    init(repository: ClientContactRepository, requests: RequestCoordinator) {
        _viewModel = StateObject(wrappedValue: ClientContactViewModel(repository: repository, requests: requests))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                Card {
                    VStack(alignment: .leading, spacing: 16) {
                        Toggle(Strings.ClientContact.toggle, isOn: $viewModel.enabled)
                            .accessibilityIdentifier("client-contact-toggle")
                        VStack(alignment: .leading, spacing: 6) {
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
                        }
                        .opacity(viewModel.enabled ? 1 : 0.5)
                    }
                }
                Text(Strings.ClientContact.hint)
                    .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    .padding(.horizontal, 4)
            }
            .padding(Spacing.lg)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(Strings.ClientContact.title)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            PrimaryButton(title: Strings.More.saveChanges, style: viewModel.canSave ? .brand : .disabled) {
                Task {
                    if await viewModel.save() { SuccessBanner.show(Strings.ClientContact.saved) } else { saveFailed = true }
                }
            }
            .padding(Spacing.lg)
            .background(.bar)
        }
        .task { await viewModel.load() }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(session.lastError ?? L("backend.requestFailed")) }
    }
}
