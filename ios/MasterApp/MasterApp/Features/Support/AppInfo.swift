import Foundation

/// The installed app's version and the public site, for "Help & support" and the About row in More.
enum AppInfo {
    static var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?" }
    static var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?" }

    /// For example "Jazu 1.0 (5) · iOS 18.1". Support messages end with it so a reply knows the app and system.
    static var supportLine: String {
        let system = ProcessInfo.processInfo.operatingSystemVersion
        let os = system.patchVersion > 0
            ? "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)" : "\(system.majorVersion).\(system.minorVersion)"
        return "Jazu \(version) (\(build)) · iOS \(os)"
    }

    /// jazu.me in the app's language: Kazakh at the root, Russian at /ru/, English (and any other language) at /en/.
    static func siteURL(language: String) -> URL {
        switch language {
        case "kk": return URL(string: "https://jazu.me/")!
        case "ru": return URL(string: "https://jazu.me/ru/")!
        default: return URL(string: "https://jazu.me/en/")!
        }
    }

    /// A localized sentence whose `[text](terms)` and `[text](privacy)` parts become links to the
    /// Terms of Use and the Privacy Policy on jazu.me in that language.
    static func legalNotice(_ text: String, language: String) -> AttributedString {
        let site = siteURL(language: language).absoluteString
        let markdown = text.replacingOccurrences(of: "](terms)", with: "](\(site)terms/)")
            .replacingOccurrences(of: "](privacy)", with: "](\(site)privacy/)")
        return (try? AttributedString(markdown: markdown, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
            ?? AttributedString(text)
    }
}

/// A page to show in `SafariView` through `.fullScreenCover(item:)`.
struct SiteLink: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
