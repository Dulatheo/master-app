import Foundation

/// Sign-in code entry: forwards to the session's own request and verify calls.
extension AuthSession: CodeVerificationSource {
    var phone: String { authPhone }

    func confirm(_ code: String) async -> Bool { await verifyCode(code) }

    func resend() async -> Bool { await requestCode(phone: authPhone) }
}
