import Foundation
import ObjectiveC

private var languageBundlePathKey: UInt8 = 0

/// Backs `Bundle.setLanguage(_:)` / `Bundle.resetLanguage()`. Swapped in
/// as `Bundle.main`'s runtime class so every `localizedString(forKey:...)`
/// lookup -- and therefore `NSLocalizedString`, and therefore `L(_:)` in
/// `Resources/Strings.swift` -- can be redirected to a specific
/// language's compiled resources without relaunching the app. This is
/// the standard technique for in-app language switching on iOS (isa-
/// swizzling `Bundle.main`, not subclassing a fresh instance, since
/// `Bundle.main` is a singleton every part of the system already holds
/// a reference to).
private final class AnyLanguageBundle: Bundle {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        guard let path = objc_getAssociatedObject(self, &languageBundlePathKey) as? String,
              let languageBundle = Bundle(path: path) else {
            return super.localizedString(forKey: key, value: value, table: tableName)
        }
        return languageBundle.localizedString(forKey: key, value: value, table: tableName)
    }
}

extension Bundle {
    /// Redirects `Bundle.main`'s localized lookups to `languageCode`'s
    /// `.lproj` resources (e.g. "en", "ru", "kk") -- Xcode compiles a
    /// String Catalog like `Localizable.xcstrings` down to the same
    /// per-language `.lproj` layout in the built app that classic
    /// `.strings` files use, so this works the same way regardless of
    /// which one the catalog started as.
    static func setLanguage(_ languageCode: String) {
        if object_getClass(Bundle.main) != AnyLanguageBundle.self {
            object_setClass(Bundle.main, AnyLanguageBundle.self)
        }
        let path = Bundle.main.path(forResource: languageCode, ofType: "lproj")
        objc_setAssociatedObject(Bundle.main, &languageBundlePathKey, path, .OBJC_ASSOCIATION_RETAIN)
    }

    /// Reverts to the device's own Language & Region resolution.
    static func resetLanguage() {
        object_setClass(Bundle.main, Bundle.self)
        objc_setAssociatedObject(Bundle.main, &languageBundlePathKey, nil, .OBJC_ASSOCIATION_RETAIN)
    }
}
