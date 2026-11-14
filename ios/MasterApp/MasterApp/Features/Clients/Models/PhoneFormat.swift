import Foundation

/// Shared input formatting for client forms; API normalization strips punctuation.
/// Kazakhstan numbers in the "add from contacts" sheet: only the 10 digits after +7 are kept.
enum KazakhPhone {
    /// Digits typed into the masked field. The country code is dropped only where it is unambiguous:
    /// after "+" (the mask's own "+7"), in a pasted 11-digit number, or a leading trunk 8.
    /// A lone 7 typed into the empty field starts the operator code (700–778), not the country code.
    static func digits(fromInput value: String) -> String {
        var digits = value.filter { $0 >= "0" && $0 <= "9" }
        let countryCode = value.hasPrefix("+") ? digits.hasPrefix("7") || digits.hasPrefix("8")
            : digits.hasPrefix("8") || (digits.count == 11 && digits.hasPrefix("7"))
        if countryCode { digits.removeFirst() }
        return String(digits.prefix(10))
    }
    /// A number from the address book: "8 705…", "+7 705…", "7705…" or already "705…".
    static func digits(fromContact value: String) -> String {
        var digits = value.filter { $0 >= "0" && $0 <= "9" }
        if digits.count > 10 && (digits.hasPrefix("7") || digits.hasPrefix("8")) { digits.removeFirst() }
        return String(digits.prefix(10))
    }
    /// "+7 (705", "+7 (705) 812", "+7 (705) 812-34", "+7 (705) 812-34-56".
    /// Every separator comes right before a digit, so a masked value never ends with one:
    /// backspace always removes a digit instead of a separator the mask would put back.
    static func mask(_ digits: String) -> String {
        guard !digits.isEmpty else { return "" }
        let d = Array(digits)
        var result = "+7 (" + String(d.prefix(3))
        if d.count > 3 { result += ") " + String(d[3..<min(6, d.count)]) }
        if d.count > 6 { result += "-" + String(d[6..<min(8, d.count)]) }
        if d.count > 8 { result += "-" + String(d[8..<min(10, d.count)]) }
        return result
    }
}

enum ContactPhoneFormat {
    static func format(_ value: String) -> String {
        var digits = String(value.filter { $0 >= "0" && $0 <= "9" }.prefix(15))
        guard !digits.isEmpty else { return value.hasPrefix("+") ? "+" : "" }
        if !value.hasPrefix("+") {
            if digits.count == 11 && (digits.hasPrefix("7") || digits.hasPrefix("8")) { digits.removeFirst() }
            digits = "7" + String(digits.prefix(10))
        }
        guard digits.hasPrefix("7"), digits.count <= 11 else { return "+" + digits }
        var result = "+7"
        for (index, digit) in digits.dropFirst().enumerated() {
            switch index {
            case 0: result += " ("
            case 3: result += ") "
            case 6, 8: result += " - "
            default: break
            }
            result.append(digit)
        }
        return result
    }
}
