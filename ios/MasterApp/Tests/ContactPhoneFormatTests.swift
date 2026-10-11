import Foundation

// ClientMocks uses localization for segment labels; these tests only exercise phone input.
func L(_ key: String) -> String { key }

@main
struct ContactPhoneFormatTests {
    static func main() {
        for value in ["7771234567", "87771234567", "77771234567", "+7 (777) 123-45-67"] {
            precondition(ContactPhoneFormat.format(value) == "+7 (777) 123 - 45 - 67")
        }
        precondition(ContactPhoneFormat.format("+12025550123") == "+12025550123")
        var typed = ""
        for digit in "7771234567" { typed = ContactPhoneFormat.format(typed + String(digit)) }
        precondition(typed == "+7 (777) 123 - 45 - 67")
        for value in ["", "+", "+7", "+7 (777", typed] {
            precondition(ContactPhoneFormat.format(ContactPhoneFormat.format(value)) == ContactPhoneFormat.format(value))
        }
        precondition(Client.phoneDigits(typed) == "77771234567")
        print("Contact phone formatting tests passed")
    }
}
