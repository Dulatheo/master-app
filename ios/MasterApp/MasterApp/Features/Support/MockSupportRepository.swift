import Foundation

/// Support contacts for previews, the mock session and tests. A test sets `error` to make the next calls fail.
final class MockSupportRepository: SupportRepository {
    var error: Error?
    private(set) var requestCount = 0

    func contacts() async throws -> SupportContacts {
        requestCount += 1
        if let error { throw error }
        return SupportContacts(
            whatsapp: "+77000000000", email: "support@example.com", hours: "10:00–20:00 (GMT+5)",
            pages: .init(ru: URL(string: "https://jazu.me/ru/support/")!, kk: URL(string: "https://jazu.me/support/")!,
                         en: URL(string: "https://jazu.me/en/support/")!))
    }
}
