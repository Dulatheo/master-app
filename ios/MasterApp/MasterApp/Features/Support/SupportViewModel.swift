import Foundation

/// Loads the support contacts and builds the links the "Help & support" screen opens.
@MainActor
final class SupportViewModel: ObservableObject {
    enum State: Equatable {
        case loading
        case loaded(SupportContacts)
        case failed
    }

    @Published private(set) var state: State = .loading
    private let repository: SupportRepository

    init(repository: SupportRepository) {
        self.repository = repository
    }

    /// A ViewModel over the real backend, or over the mock repository without one.
    static func make(_ session: AuthSession) -> SupportViewModel {
        SupportViewModel(repository: session.backend.map { BackendSupportRepository(backend: $0) } ?? MockSupportRepository())
    }

    func load() async {
        if case .loaded = state { return }
        state = .loading
        do { state = .loaded(try await repository.contacts()) } catch { state = .failed }
    }

    /// A wa.me link: it opens the chat in WhatsApp, or WhatsApp's site when the app is not installed.
    static func whatsappURL(_ contacts: SupportContacts, message: String) -> URL? {
        let digits = contacts.whatsapp.filter(\.isNumber)
        guard !digits.isEmpty else { return nil }
        return URL(string: "https://wa.me/\(digits)?text=\(queryValue(message))")
    }

    /// The email starts with an empty line for the master's text and ends with [appLine].
    static func emailURL(_ contacts: SupportContacts, subject: String, appLine: String) -> URL? {
        URL(string: "mailto:\(contacts.email)?subject=\(queryValue(subject))&body=\(queryValue("\n\n" + appLine))")
    }

    /// The prefilled WhatsApp text: the greeting, then the app version and platform on their own line.
    static func message(_ text: String, appLine: String) -> String { "\(text)\n\n\(appLine)" }

    /// The support page in the app's language; English for any other language.
    static func pageURL(_ contacts: SupportContacts, language: String) -> URL {
        switch language {
        case "ru": return contacts.pages.ru
        case "kk": return contacts.pages.kk
        default: return contacts.pages.en
        }
    }

    /// The language the app shows: the chosen one, or the system's.
    static var appLanguage: String {
        let chosen = LocalizationManager.shared.currentLanguage
        return chosen == .system ? (Bundle.main.preferredLocalizations.first ?? "en") : chosen.rawValue
    }

    nonisolated static func queryValue(_ text: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return text.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
    }
}
