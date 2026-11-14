import Foundation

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
        kazakhPhoneMask()
        print("Contact phone formatting tests passed")
    }

    /// The "add from contacts" sheet: SwiftUI's onChange re-masks every edit, like the field does.
    static func kazakhPhoneMask() {
        func edit(_ value: String) -> String { KazakhPhone.mask(KazakhPhone.digits(fromInput: value)) }
        for contact in ["+7 778 388 34 34", "8 778 388 34 34", "+7\u{00A0}(778)\u{00A0}388-34-34", "77783883434", "778 388 34 34"] {
            precondition(KazakhPhone.digits(fromContact: contact) == "7783883434", contact)
        }
        var field = KazakhPhone.mask(KazakhPhone.digits(fromContact: "+7 778 388 34 34"))
        precondition(field == "+7 (778) 388-34-34")
        var steps = 0
        while !field.isEmpty {
            let digitsBefore = KazakhPhone.digits(fromInput: field).count
            field = edit(String(field.dropLast()))
            precondition(KazakhPhone.digits(fromInput: field).count == digitsBefore - 1, "backspace left \(field)")
            steps += 1
        }
        precondition(steps == 10)
        // Typing the number back into the emptied field, digit by digit, operator code first.
        for digit in "7783883434" { field = edit(field + String(digit)) }
        precondition(field == "+7 (778) 388-34-34")
        precondition(edit("8") == "" && edit("87") == "+7 (7")
        for value in ["", "+7 (7", "+7 (778", "+7 (778) 3", "+7 (778) 388-3", field] {
            precondition(edit(value) == value, value)
        }
    }
}
