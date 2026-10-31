import SwiftUI

/// A contact picked from the phone, waiting for confirmation in [AddContactSheet].
struct ContactDraft: Identifiable {
    let id = UUID()
    let name: String
    let phone: String
}

/// Design "Добавить клиента из контактов": a bottom sheet confirming the picked contact.
/// Name and phone can be corrected; "Добавить" stays pale until both are valid.
struct AddContactSheet: View {
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var clients: ClientsStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var phoneText: String
    @State private var tried = false
    @State private var saving = false
    @State private var saveError: String?
    @State private var height: CGFloat = 380
    private let clientID = UUID()
    let onAdded: () -> Void

    private static let field = Color(hex: 0xF2F6F4)
    private static let secondary = Color(hex: 0x7B848D)
    private static let ring = Color(hex: 0xE3A58C)

    init(draft: ContactDraft, onAdded: @escaping () -> Void = {}) {
        _name = State(initialValue: draft.name)
        _phoneText = State(initialValue: KazakhPhone.mask(KazakhPhone.digits(fromContact: draft.phone)))
        self.onAdded = onAdded
    }

    private var digits: String { KazakhPhone.digits(fromInput: phoneText) }
    private var nameValid: Bool { !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var duplicate: Client? {
        digits.count == 10 ? clients.client(withPhoneDigits: "7" + digits) : nil
    }
    private var phoneValid: Bool { digits.count == 10 && duplicate == nil }
    private var valid: Bool { nameValid && phoneValid }
    private var initials: String {
        let letters = name.split(whereSeparator: \.isWhitespace).prefix(2).compactMap(\.first).map { String($0).uppercased() }
        return letters.isEmpty ? "?" : letters.joined()
    }
    private var message: String? {
        if let saveError { return saveError }
        guard tried, !valid else { return nil }
        if !nameValid { return L("contactSheet.nameRequired") }
        if let duplicate { return Strings.AddClient.duplicatePhone(duplicate.name) }
        return L("contactSheet.phoneRequired")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text(initials)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(AppColor.brand)
                    .frame(width: 52, height: 52)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0xEEF6F3)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("contactSheet.title")).font(.system(size: 19, weight: .bold)).foregroundColor(AppColor.ink)
                    Text(L("contactSheet.subtitle")).font(.system(size: 13)).foregroundColor(Self.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                field(L("contactSheet.name"), invalid: tried && !nameValid) {
                    TextField(L("contactSheet.namePlaceholder"), text: $name)
                        .textContentType(.name)
                        .textInputAutocapitalization(.words)
                        .onChange(of: name) { _ in saveError = nil }
                }
                field(L("contactSheet.phone"), invalid: tried && !phoneValid) {
                    TextField("+7 (___) ___-__-__", text: $phoneText)
                        .keyboardType(.phonePad)
                        .textContentType(.telephoneNumber)
                        .monospacedDigit()
                        .onChange(of: phoneText) { value in
                            saveError = nil
                            let masked = KazakhPhone.mask(KazakhPhone.digits(fromInput: value))
                            if masked != value { phoneText = masked }
                        }
                }
                if let message {
                    Text(message)
                        .font(.system(size: 12.5))
                        .foregroundColor(Color(hex: 0xB0532F))
                        .padding(.horizontal, 4)
                }
            }
            .padding(.top, 18)
            HStack(spacing: 8) {
                pill(L("contactSheet.cancel"), foreground: Color(hex: 0x5B646D), background: Self.field) { dismiss() }
                pill(L("contactSheet.add"), foreground: .white, background: valid ? AppColor.brand : Color(hex: 0xA9D8C6), action: save)
                    .disabled(saving)
            }
            .padding(.top, 18)
        }
        .padding(.horizontal, 20)
        .padding(.top, 26)
        .padding(.bottom, 30)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { height = proxy.size.height }
                .onChange(of: proxy.size.height) { height = $0 }
        })
        .frame(maxHeight: .infinity, alignment: .top)
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(.white)
        .interactiveDismissDisabled(saving)
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
    }

    private func field<Content: View>(_ label: String, invalid: Bool, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 11.5, weight: .medium)).foregroundColor(Self.secondary)
            content().font(.system(size: 16, weight: .semibold)).foregroundColor(AppColor.ink)
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Self.field))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(invalid ? Self.ring : .clear, lineWidth: 1.5))
    }

    private func pill(_ title: String, foreground: Color, background: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(foreground)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Capsule().fill(background))
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard valid else { tried = true; return }
        guard !saving else { return }
        saving = true
        Task {
            let ok = await clients.create(id: clientID, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                               phone: "+7" + digits, note: "")
            saving = false
            if ok {
                onAdded()
                dismiss()
                SuccessBanner.show(L("banner.clientAdded"))
            } else {
                saveError = session.lastError ?? Strings.AddClient.saveError
            }
        }
    }
}
