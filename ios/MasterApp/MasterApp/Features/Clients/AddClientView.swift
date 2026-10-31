import SwiftUI

/// Standalone client creation. The draft enters the roster after saving succeeds.
struct AddClientView: View {
    @EnvironmentObject private var session: AuthSession
    @EnvironmentObject private var clients: ClientsStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusedField: Field?
    @State private var name = ""
    @State private var phone = ""
    @State private var note = ""
    @State private var confirmDiscard = false
    @State private var showSaveError = false
    @State private var isSaving = false
    @State private var clientID = UUID()
    let onCreate: () -> Void

    private enum Field { case name, phone, note }

    init(onCreate: @escaping () -> Void = {}) {
        self.onCreate = onCreate
    }

    private var isDirty: Bool { !name.isEmpty || !phone.isEmpty || !note.isEmpty }
    private var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Strings.AddClient.nameRequired
        }
        let digits = Client.phoneDigits(BackendContact.normalizedPhone(phone))
        if !(7...15).contains(digits.count) || phone.contains(where: \.isLetter) {
            return Strings.AddClient.phoneRequired
        }
        if let existing = clients.client(withPhoneDigits: digits) {
            return Strings.AddClient.duplicatePhone(existing.name)
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(Strings.AddClient.subtitle)
                        .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            EyebrowText(text: Strings.AddClient.phone)
                            HStack {
                                TextField(Strings.AddClient.phonePlaceholder, text: $phone)
                                    .textContentType(.telephoneNumber)
                                    .keyboardType(.phonePad)
                                    .focused($focusedField, equals: .phone)
                                    .onChange(of: phone) { value in
                                        let formatted = ContactPhoneFormat.format(value)
                                        if phone != formatted { phone = formatted }
                                    }
                                ContactImportButton { selectedName, selectedPhone in
                                    name = selectedName
                                    phone = ContactPhoneFormat.format(selectedPhone)
                                    focusedField = nil
                                }
                            }
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            EyebrowText(text: Strings.AddClient.name)
                            TextField(Strings.AddClient.namePlaceholder, text: $name)
                                .textContentType(.name)
                                .textInputAutocapitalization(.words)
                                .focused($focusedField, equals: .name)
                                .submitLabel(.next)
                                .onSubmit { focusedField = .note }
                        }
                    }
                    Card {
                        VStack(alignment: .leading, spacing: 10) {
                            EyebrowText(text: Strings.AddClient.note)
                            TextField(Strings.AddClient.notePlaceholder, text: $note, axis: .vertical)
                                .lineLimit(3...6)
                                .focused($focusedField, equals: .note)
                        }
                    }
                }
                .font(AppFont.body)
                .foregroundColor(AppColor.ink)
                .padding(Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppColor.screenBackground.ignoresSafeArea())
            .navigationTitle(Strings.AddClient.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.light, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(Strings.AddClient.cancel) {
                        if isDirty { confirmDiscard = true } else { dismiss() }
                    }
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(Strings.AddClient.done) { focusedField = nil }
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    if let message = validationMessage {
                        Text(message).font(.caption).foregroundColor(AppColor.textSecondary)
                    }
                    PrimaryButton(title: Strings.AddClient.save,
                                  style: validationMessage == nil && !isSaving ? .dark : .disabled) {
                        save()
                    }
                }
                .padding(.horizontal, Spacing.lg)
                .padding(.vertical, 12)
                .background(AppColor.cardBackground)
            }
        }
        .tint(AppColor.brand)
        .preferredColorScheme(.light)
        .interactiveDismissDisabled(isDirty || isSaving)
        .disabled(isSaving)
        .alert(Strings.AddClient.discardTitle, isPresented: $confirmDiscard) {
            Button(Strings.AddClient.discard, role: .destructive) { dismiss() }
            Button(Strings.AddClient.keepEditing, role: .cancel) {}
        }
        .alert(Strings.AddClient.saveError, isPresented: $showSaveError) {
            Button(Strings.AddClient.done, role: .cancel) {}
        } message: {
            Text(session.lastError ?? validationMessage ?? Strings.AddClient.checkDetails)
        }
    }

    private func save() {
        guard validationMessage == nil, !isSaving else { return }
        isSaving = true
        Task {
            if await clients.create(id: clientID, name: name, phone: phone, note: note) {
                onCreate()
                dismiss()
            } else {
                showSaveError = true
            }
            isSaving = false
        }
    }
}

#Preview {
    AddClientView().appEnvironment(AppDependencies())
}
