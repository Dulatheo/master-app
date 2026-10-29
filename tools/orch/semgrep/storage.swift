func examples(token: String, introSeen: Bool) {
    // ruleid: masterapp-ios-token-in-userdefaults
    UserDefaults.standard.set(token, forKey: "accessToken")
    let defaults = UserDefaults.standard
    // ruleid: masterapp-ios-token-in-userdefaults
    defaults.set(token, forKey: "session")
    // ok: masterapp-ios-token-in-userdefaults
    UserDefaults.standard.set(introSeen, forKey: "introSeen")
}

struct Settings {
    // ruleid: masterapp-ios-token-in-userdefaults
    @AppStorage("refreshToken") var refresh = ""
    // ok: masterapp-ios-token-in-userdefaults
    @AppStorage("language") var language = "ru"
}
