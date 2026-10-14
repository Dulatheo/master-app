import Contacts
import SwiftUI

/// Contacts stay on the device; only the chosen name and phone enter the client draft.
struct ContactImportButton: View {
    var onSelect: (String, String) -> Void
    @State private var showingPicker = false
    var body: some View {
        Button { showingPicker = true } label: {
            Image("ContactImportIcon")
                .resizable()
                .frame(width: 42, height: 42)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(L("clients.fromContacts"))
        .sheet(isPresented: $showingPicker) {
            ClientContactPicker(onSelect: { name, phone in
                showingPicker = false
                onSelect(name, phone)
            }, onCancel: { showingPicker = false })
        }
    }
}

struct DevicePhone: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let phone: String

    static func rows(from contact: CNContact) -> [DevicePhone] {
        let name = (CNContactFormatter.string(from: contact, style: .fullName) ?? contact.organizationName)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return contact.phoneNumbers.compactMap { value in
            let phone = value.value.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return phone.isEmpty ? nil : DevicePhone(id: contact.identifier + "/" + value.identifier, name: name, phone: phone)
        }
    }

    static func filter(_ rows: [DevicePhone], query: String) -> [DevicePhone] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return rows }
        let digits = text.filter(\.isNumber)
        return rows.filter {
            $0.name.localizedStandardContains(text) || $0.phone.contains(text) ||
                (!digits.isEmpty && !text.contains(where: \.isLetter) && $0.phone.filter(\.isNumber).contains(digits))
        }
    }
}

/// One permission operation per process, shared by both client creation entry points.
/// The system prompt itself can activate the scene, so scene changes must never request access.
private actor DeviceContactLoader {
    static let shared = DeviceContactLoader()
    struct Snapshot: Sendable {
        let rows: [DevicePhone]
        let allowed: Bool
        let limited: Bool
    }
    private var permissionTask: Task<Void, Error>?
    private var requestedPermission = false

    func load() async throws -> Snapshot {
        if let permissionTask {
            try await permissionTask.value
        } else if !requestedPermission {
            requestedPermission = true
            let task = Task.detached(priority: .userInitiated) {
                if CNContactStore.authorizationStatus(for: .contacts) == .notDetermined {
                    _ = try await CNContactStore().requestAccess(for: .contacts)
                }
            }
            permissionTask = task
            defer { permissionTask = nil }
            try await task.value
        }
        // All Contacts initialization, authorization checks and enumeration stay off the UI thread.
        return try await Task.detached(priority: .userInitiated) {
            let status = CNContactStore.authorizationStatus(for: .contacts)
            var limited = false
            if #available(iOS 18, *) { limited = status == .limited }
            let allowed = status == .authorized || limited
            guard allowed else { return Snapshot(rows: [], allowed: false, limited: false) }
            let store = CNContactStore()
            let request = CNContactFetchRequest(keysToFetch: [
                CNContactIdentifierKey as CNKeyDescriptor,
                CNContactPhoneNumbersKey as CNKeyDescriptor,
                CNContactOrganizationNameKey as CNKeyDescriptor,
                CNContactFormatter.descriptorForRequiredKeys(for: .fullName)
            ])
            request.sortOrder = .userDefault
            var rows: [DevicePhone] = []
            try store.enumerateContacts(with: request) { contact, _ in
                rows.append(contentsOf: DevicePhone.rows(from: contact))
            }
            #if DEBUG
            print("[DeviceContacts] Loaded \(rows.count) phone rows; limited=\(limited); mainThread=\(Thread.isMainThread)")
            #endif
            return Snapshot(rows: rows, allowed: true, limited: limited)
        }.value
    }
}

private struct ClientContactPicker: View {
    let onSelect: (String, String) -> Void
    let onCancel: () -> Void
    @Environment(\.scenePhase) private var scenePhase
    @State private var rows: [DevicePhone] = []
    @State private var visible: [DevicePhone] = []
    @State private var query = ""
    @State private var loading = true
    @State private var loadRunning = false
    @State private var returningFromSettings = false
    @State private var denied = false
    @State private var failed = false
    @State private var limited = false
    private struct FilterKey: Equatable {
        var rows: [DevicePhone]
        var query: String
    }
    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    ProgressView()
                } else if denied {
                    VStack(spacing: 16) {
                        Text(L("contacts.permission"))
                        Button(L("contacts.settings"), action: openSettings)
                    }.padding(Spacing.lg)
                } else if failed {
                    VStack(spacing: 16) {
                        Text(L("clients.contactImportError"))
                        Button(L("contacts.retry")) { Task { await load() } }
                    }.padding(Spacing.lg)
                } else {
                    List {
                        if limited {
                            Section {
                                Text(L("contacts.limited")).font(.caption)
                                Button(L("contacts.settings"), action: openSettings)
                            }
                        }
                        if visible.isEmpty {
                            Text(L(rows.isEmpty ? "contacts.empty" : "clients.noResults"))
                                .foregroundColor(AppColor.textSecondary)
                        }
                        ForEach(visible) { contact in
                            Button { onSelect(contact.name, contact.phone) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(contact.name.isEmpty ? L("contacts.noName") : contact.name)
                                        .font(AppFont.rowTitle).foregroundColor(AppColor.ink)
                                    Text(ContactPhoneFormat.format(contact.phone))
                                        .font(AppFont.body).foregroundColor(AppColor.textSecondary)
                                }.padding(.vertical, 4)
                            }
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(AppColor.screenBackground)
            .navigationTitle(L("clients.fromContacts"))
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: L("contacts.search"))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(Strings.AddClient.cancel, action: onCancel) } }
        }
        .task { await load() }
        .onChange(of: scenePhase) { phase in
            if phase == .active, returningFromSettings {
                returningFromSettings = false
                Task { await load() }
            }
        }
        .task(id: FilterKey(rows: rows, query: query)) {
            let snapshot = rows, search = query
            let task = Task.detached(priority: .userInitiated) { DevicePhone.filter(snapshot, query: search) }
            let result = await withTaskCancellationHandler(operation: { await task.value }, onCancel: { task.cancel() })
            if !Task.isCancelled { visible = result }
        }
    }

    @MainActor private func load() async {
        guard !loadRunning else { return }
        loadRunning = true
        loading = true; failed = false
        defer { loading = false; loadRunning = false }
        do {
            let snapshot = try await DeviceContactLoader.shared.load()
            guard !Task.isCancelled else { return }
            denied = !snapshot.allowed
            limited = snapshot.limited
            rows = snapshot.rows
        } catch is CancellationError {
            // Closing this screen cancels presentation without restarting the permission prompt.
        } catch {
            failed = true
            rows = []; visible = []
        }
    }
    private func openSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        returningFromSettings = true
        UIApplication.shared.open(url)
    }
}
