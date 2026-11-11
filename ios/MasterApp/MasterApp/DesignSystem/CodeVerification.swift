import Foundation
import Combine

/// What a code-entry screen verifies. Decides the screen copy and
/// whether the confirm button is destructive.
enum CodeVerificationType {
    case createAccount
    case deleteAccount

    var title: String {
        switch self {
        case .createAccount: return Strings.Auth.codeTitle
        case .deleteAccount: return Strings.Account.deleteCodeTitle
        }
    }

    func subtitle(phone: String) -> String {
        switch self {
        case .createAccount: return Strings.Auth.codeSubtitle(phone: phone)
        case .deleteAccount: return Strings.Account.deleteCodeSubtitle(phone: phone)
        }
    }

    var confirmTitle: String {
        switch self {
        case .createAccount: return Strings.Auth.confirm
        case .deleteAccount: return Strings.Account.deleteConfirm
        }
    }

    var isDestructive: Bool { self == .deleteAccount }
}

/// Data and actions behind a code-entry screen. A source sets `lastError`
/// before `confirm` or `resend` return `false`.
@MainActor
protocol CodeVerificationSource: ObservableObject {
    var phone: String { get }
    var resendAvailableAt: Date { get }
    var isBusy: Bool { get }
    var lastError: String? { get }
    func confirm(_ code: String) async -> Bool
    func resend() async -> Bool
}
