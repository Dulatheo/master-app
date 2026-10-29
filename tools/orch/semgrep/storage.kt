fun examples(prefs: SharedPreferences, token: String, server: String, iv: String, data: String) {
    val editor = prefs.edit()
    // ruleid: masterapp-android-token-in-plain-prefs
    editor.putString("access_token", token)
    // ok: masterapp-android-token-in-plain-prefs
    editor.putString(storageKey(server), "$iv:$data")
    // ok: masterapp-android-token-in-plain-prefs
    editor.putString("language", "ru")
}
