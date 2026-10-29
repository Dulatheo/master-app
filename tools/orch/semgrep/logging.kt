fun examples(phone: String, rows: List<String>, token: String) {
    // ruleid: masterapp-log-sensitive-value-kotlin
    Log.d("Auth", "Signing in $phone")
    // ruleid: masterapp-log-sensitive-value-kotlin
    android.util.Log.d("Auth", token)
    // ok: masterapp-log-sensitive-value-kotlin
    Log.d("Contacts", "Loaded ${rows.size} phone rows")
}
