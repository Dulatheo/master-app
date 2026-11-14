import Foundation

/// The "Help & support" contacts. The backend serves them (`GET /v1/support`) so they change without a release.
struct SupportContacts: Decodable, Equatable {
    struct Pages: Decodable, Equatable {
        let ru: URL
        let kk: URL
        let en: URL
    }
    /// International format, for example "+77001234567".
    let whatsapp: String
    let email: String
    /// Shown as is, for example "10:00–20:00 (GMT+5)".
    let hours: String
    /// The support page (FAQ, account deletion) in each app language.
    let pages: Pages
}

@MainActor
protocol SupportRepository: AnyObject {
    func contacts() async throws -> SupportContacts
}

/// The route is public: the sign-in and registration screens show it before there is a session.
final class BackendSupportRepository: SupportRepository {
    private let backend: BackendClient

    init(backend: BackendClient) {
        self.backend = backend
    }

    func contacts() async throws -> SupportContacts {
        try await backend.get("support", authenticated: false)
    }
}
