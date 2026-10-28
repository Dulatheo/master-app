import SwiftUI

// "Группы клиентов": the master's thresholds for New / Regular / Lapsed clients.
// The server decides each client's group from completed visits, so iOS and
// Android always agree; this screen edits the thresholds and previews counts.

/// Colours per group, from the "Клиенты" and "Группы клиентов" designs.
struct ClientGroupStyle {
    let dot: Color
    let fill: Color
    let text: Color

    static func of(_ group: ClientSegment) -> ClientGroupStyle {
        switch group {
        case .new: return ClientGroupStyle(dot: Color(hex: 0x0F9E72), fill: Color(hex: 0xE3F3EC), text: Color(hex: 0x0B7A58))
        case .regular: return ClientGroupStyle(dot: Color(hex: 0x3A7BD5), fill: Color(hex: 0xE6EEFA), text: Color(hex: 0x2F66B3))
        case .lapsed: return ClientGroupStyle(dot: Color(hex: 0xE08A2E), fill: Color(hex: 0xFCEFE0), text: Color(hex: 0xB86A1C))
        }
    }
    static let blocked = ClientGroupStyle(dot: Color(hex: 0xB0532F), fill: Color(hex: 0xFBEAE3), text: Color(hex: 0xB0532F))
}

// MARK: - Screen

struct ClientGroupsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var draft: ClientGroupSettings?
    @State private var counts: ClientGroupCounts?
    @State private var loadFailed = false
    @State private var editing: Field?
    /// New and long-ago limit each other; the hint goes to the one changed last.
    @State private var conflict: Field = .lapsedDays
    @State private var saveFailed = false

    enum Field: String, Identifiable {
        case newDays, regularVisits, regularDays, lapsedDays
        var id: String { rawValue }
    }

    private static let label = Color(hex: 0x3D454D)
    private static let divider = Color(hex: 0xF1F5F3)
    private static let pillFill = Color(hex: 0xE3F3EC)
    private static let pillOpenFill = Color(hex: 0xD4EFE2)
    private static let pillText = Color(hex: 0x0B7A58)
    private static let errorFill = Color(hex: 0xFBEAE3)
    private static let errorText = Color(hex: 0xB0532F)
    private static let resetOff = Color(hex: 0xB8C0C6)
    private static let saveOff = Color(hex: 0xC9D6D0)

    private var value: ClientGroupSettings { draft ?? appState.clientGroups }
    private func error(for field: Field) -> String? {
        guard !value.isValid, field == .newDays || field == .lapsedDays else { return nil }
        return field == .newDays ? String(format: L("clientGroups.mustBeShorter"), Plural.days(value.lapsedDays))
            : String(format: L("clientGroups.mustExceed"), Plural.days(value.newDays))
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                Text(L("clientGroups.intro"))
                    .font(.system(size: 13))
                    .lineSpacing(3)
                    .foregroundColor(AppColor.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .padding(.bottom, 4)
                if loadFailed {
                    Text(L("clientGroups.loadFailed"))
                        .font(.system(size: 13))
                        .foregroundColor(Self.errorText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
                card(.new, sentence: L("clientGroups.newSentence"), fields: ["days": .newDays],
                     error: conflict == .newDays ? error(for: .newDays) : nil)
                card(.regular, sentence: L("clientGroups.regularSentence"), fields: ["visits": .regularVisits, "days": .regularDays])
                card(.lapsed, sentence: L("clientGroups.lapsedSentence"), fields: ["days": .lapsedDays],
                     error: conflict == .lapsedDays ? error(for: .lapsedDays) : nil)
                Button(L("clientGroups.reset")) { withAnimation(.easeInOut(duration: 0.2)) { draft = .defaults } }
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundColor(value == .defaults ? Self.resetOff : AppColor.brand)
                    .disabled(value == .defaults)
                    .padding(.vertical, 10)
                    .padding(.horizontal, 18)
                    .padding(.top, 6)
                Text(L("clientGroups.blockedNote"))
                    .font(.system(size: 12))
                    .foregroundColor(AppColor.textMuted)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
        .background(AppColor.screenBackground.ignoresSafeArea())
        .navigationTitle(L("more.clientGroups"))
        .navigationBarTitleDisplayMode(.large)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom) { saveBar }
        .refreshable { await reload() }
        .task { await reload() }
        // Live counts: each change previews with the unsaved values.
        .task(id: draft) {
            guard let draft, draft.isValid else { return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            if let page = try? await appState.loadClientGroups(preview: draft) { counts = page.counts }
        }
        .sheet(item: $editing) { field in
            ClientGroupWheelSheet(field: field, value: bindingFor(field), count: count(for: group(of: field)),
                                  error: field == conflict ? error(for: field) : nil)
        }
        .alert(L("backend.errorTitle"), isPresented: $saveFailed) {
            Button(Strings.Registration.done, role: .cancel) {}
        } message: { Text(appState.lastError ?? L("backend.requestFailed")) }
    }

    private func reload() async {
        do {
            let page = try await appState.loadClientGroups(preview: draft)
            if draft == nil { counts = page.counts } else if let draft, draft.isValid { counts = page.counts }
            loadFailed = false
        } catch is CancellationError {
        } catch { loadFailed = true }
    }

    // MARK: Card

    private func card(_ group: ClientSegment, sentence: String, fields: [String: Field], error: String? = nil) -> some View {
        let style = ClientGroupStyle.of(group)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Circle().fill(style.dot).frame(width: 10, height: 10)
                Text(group.groupTitle).font(.system(size: 16, weight: .bold)).foregroundColor(AppColor.ink)
            }
            FlowLayout(spacing: 4, lineSpacing: 4) {
                ForEach(Array(pieces(sentence, fields: fields).enumerated()), id: \.offset) { _, piece in
                    switch piece {
                    case .word(let word):
                        Text(word).font(.system(size: 15)).foregroundColor(Self.label).frame(height: 34)
                    case .field(let field):
                        pill(field, bad: (field == .newDays || field == .lapsedDays) && error != nil)
                    }
                }
            }
            if let error {
                Text(error)
                    .font(.system(size: 12.5))
                    .foregroundColor(Self.errorText)
                    .padding(.top, -4)
            }
            Rectangle().fill(Self.divider).frame(height: 1)
            HStack {
                Text(L("clientGroups.inGroup")).font(.system(size: 13)).foregroundColor(AppColor.textSecondary)
                Spacer()
                Text(count(for: group).map(Plural.clients) ?? "—")
                    .font(.system(size: 14, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(style.text)
                    .contentTransition(.numericText())
                    .animation(.easeInOut(duration: 0.2), value: count(for: group))
            }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 17)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(AppColor.cardBackground))
    }

    private enum Piece { case word(String), field(Field) }

    /// "Не меньше {visits} за последние {days}" → words and tappable values, so lines wrap naturally.
    private func pieces(_ sentence: String, fields: [String: Field]) -> [Piece] {
        var result: [Piece] = []
        var rest = Substring(sentence)
        while let open = rest.firstIndex(of: "{"), let close = rest[open...].firstIndex(of: "}") {
            result += rest[..<open].split(separator: " ").map { .word(String($0)) }
            if let field = fields[String(rest[rest.index(after: open)..<close])] { result.append(.field(field)) }
            rest = rest[rest.index(after: close)...]
        }
        result += rest.split(separator: " ").map { .word(String($0)) }
        return result
    }

    private func pill(_ field: Field, bad: Bool) -> some View {
        Button { editing = field } label: {
            HStack(spacing: 5) {
                Text(label(field, value: get(field)))
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 15, weight: .bold))
            .foregroundColor(bad ? Self.errorText : Self.pillText)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(bad ? Self.errorFill : (editing == field ? Self.pillOpenFill : Self.pillFill)))
        }
        .buttonStyle(.plain)
        .animation(.easeInOut(duration: 0.2), value: bad)
    }

    // MARK: Save

    private var saveBar: some View {
        let enabled = value.isValid && !appState.isBusy
        return Button {
            Task {
                if await appState.saveClientGroups(value) {
                    draft = nil
                    SuccessBanner.show(L("banner.settingsSaved"))
                    await reload()
                } else { saveFailed = true }
            }
        } label: {
            Text(L("clientGroups.save"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 15)
                .background(Capsule().fill(enabled ? AppColor.brand : Self.saveOff))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(AppColor.screenBackground.ignoresSafeArea())
        .overlay(alignment: .top) { Rectangle().fill(Color(hex: 0xE3E9E6)).frame(height: 1) }
    }

    // MARK: Values

    private func get(_ field: Field) -> Int {
        switch field {
        case .newDays: return value.newDays
        case .regularVisits: return value.regularVisits
        case .regularDays: return value.regularDays
        case .lapsedDays: return value.lapsedDays
        }
    }

    private func bindingFor(_ field: Field) -> Binding<Int> {
        Binding(get: { get(field) }, set: { newValue in
            if field == .newDays || field == .lapsedDays { conflict = field }
            var next = value
            switch field {
            case .newDays: next.newDays = newValue
            case .regularVisits: next.regularVisits = newValue
            case .regularDays: next.regularDays = newValue
            case .lapsedDays: next.lapsedDays = newValue
            }
            draft = next
        })
    }

    private func group(of field: Field) -> ClientSegment {
        switch field {
        case .newDays: return .new
        case .regularVisits, .regularDays: return .regular
        case .lapsedDays: return .lapsed
        }
    }

    /// Unsaved invalid values have no preview; the saved counts stand in.
    private func count(for group: ClientSegment) -> Int? { counts?.count(group) }

    func label(_ field: Field, value: Int) -> String {
        field == .regularVisits ? Plural.visits(value) : Plural.days(value)
    }
}

/// Bottom sheet with a wheel for one threshold, as in the design: group title, "Готово",
/// what is being chosen, the wheel, and the live count of the group.
private struct ClientGroupWheelSheet: View {
    @Environment(\.dismiss) private var dismiss
    let field: ClientGroupsView.Field
    @Binding var value: Int
    let count: Int?
    let error: String?

    private var group: ClientSegment {
        switch field {
        case .newDays: return .new
        case .regularVisits, .regularDays: return .regular
        case .lapsedDays: return .lapsed
        }
    }
    private var options: [Int] {
        switch field {
        case .newDays: return ClientGroupSettings.newOptions
        case .regularVisits: return ClientGroupSettings.regularVisitOptions
        case .regularDays: return ClientGroupSettings.regularDayOptions
        case .lapsedDays: return ClientGroupSettings.lapsedOptions
        }
    }
    private var hint: String {
        switch field {
        case .newDays: return L("clientGroups.pickNew")
        case .regularVisits: return L("clientGroups.pickRegularVisits")
        case .regularDays: return L("clientGroups.pickRegularDays")
        case .lapsedDays: return L("clientGroups.pickLapsed")
        }
    }

    var body: some View {
        let style = ClientGroupStyle.of(group)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                HStack(spacing: 9) {
                    Circle().fill(style.dot).frame(width: 10, height: 10)
                    Text(group.groupTitle).font(.system(size: 17, weight: .bold)).foregroundColor(AppColor.ink)
                }
                Spacer()
                Button(Strings.Registration.done) { dismiss() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(AppColor.brand)
            }
            Text(hint).font(.system(size: 13)).foregroundColor(AppColor.textSecondary).padding(.top, -6)
            Picker(hint, selection: $value) {
                ForEach(options, id: \.self) { option in
                    Text(field == .regularVisits ? Plural.visits(option) : Plural.days(option)).tag(option)
                }
            }
            .pickerStyle(.wheel)
            .frame(height: 200)
            HStack {
                Text(L("clientGroups.inGroup")).font(.system(size: 13.5)).foregroundColor(Color(hex: 0x5B646D))
                Spacer()
                Text(count.map(Plural.clients) ?? "—")
                    .font(.system(size: 15, weight: .bold))
                    .monospacedDigit()
                    .foregroundColor(style.text)
            }
            .padding(.vertical, 13)
            .padding(.horizontal, 16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color(hex: 0xF6F9F8)))
            if let error {
                Text(error).font(.system(size: 12.5)).foregroundColor(Color(hex: 0xB0532F)).padding(.top, -6)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 22)
        .padding(.bottom, 12)
        .presentationDetents([.height(error == nil ? 420 : 446)])
        .presentationBackground(Color.white)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .preferredColorScheme(.light)
    }
}
