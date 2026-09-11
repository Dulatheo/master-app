import Foundation
import Combine

/// One of the 3 languages this app ships, or `.system` to follow the
/// device's own Language & Region setting.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case en
    case ru
    case kk

    var id: String { rawValue }

    /// Each option's own name -- for `.en`/`.ru`/`.kk` these are
    /// autonyms ("Русский" stays "Русский" no matter which language is
    /// currently active), not translated prose, so they're fixed here
    /// rather than routed through the catalog.
    var displayName: String {
        switch self {
        case .system: return L("more.languageSystemOption")
        case .en: return "English"
        case .ru: return "Русский"
        case .kk: return "Қазақша"
        }
    }
}

/// Lets the user override the app's UI language from More > Language,
/// on top of it following the device's own Language & Region setting by
/// default. Applies immediately, with no relaunch, via
/// `Bundle.setLanguage(_:)` (see `Bundle+Language.swift`) -- pair this
/// with `RootView` giving its content an `.id(localization.currentLanguage)`
/// so SwiftUI actually rebuilds every already-rendered `Text` once the
/// underlying bundle changes. The choice is persisted in UserDefaults:
/// unlike this app's mock booking data, a language preference is
/// something a real user expects to stick across launches.
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()

    private static let storageKey = "AppLanguageOverride"

    @Published var currentLanguage: AppLanguage {
        didSet {
            guard currentLanguage != oldValue else { return }
            Self.apply(currentLanguage)
            UserDefaults.standard.set(currentLanguage.rawValue, forKey: Self.storageKey)
        }
    }

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey)
        currentLanguage = stored.flatMap(AppLanguage.init(rawValue:)) ?? .system
        Self.apply(currentLanguage)
    }

    private static func apply(_ language: AppLanguage) {
        switch language {
        case .system:
            Bundle.resetLanguage()
        case .en, .ru, .kk:
            Bundle.setLanguage(language.rawValue)
        }
    }
}
