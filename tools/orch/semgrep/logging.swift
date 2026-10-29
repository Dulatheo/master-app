func examples(phone: String, rows: [String], token: String) {
    // ruleid: masterapp-log-sensitive-value-swift
    print("Signing in \(phone)")
    // ruleid: masterapp-log-sensitive-value-swift
    print(token)
    // ok: masterapp-log-sensitive-value-swift
    print("[DeviceContacts] Loaded \(rows.count) phone rows")
}
