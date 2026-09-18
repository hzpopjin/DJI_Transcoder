#if DEBUG
import Combine
import Foundation
import SwiftUI

/// Forces the whole app into a chosen language at runtime, without a relaunch.
///
/// `String(localized:)` (used ~190 times) resolves through `Bundle.main` and ignores the
/// SwiftUI `\.locale` environment, so we re-point `Bundle.main` at the chosen `.lproj` and
/// re-root the view tree (see `PocketHelperApp`) so every string is resolved again.
@MainActor
final class LocalizationManager: ObservableObject {
    static let shared = LocalizationManager()
    private static let storageKey = "PocketHelper.debugLanguageOverride"

    enum Language: String, CaseIterable, Identifiable {
        case system
        case chinese
        case english

        var id: String { rawValue }

        var title: String {
            switch self {
            case .system: "Automatic"
            case .chinese: "Chinese"
            case .english: "English"
            }
        }

        var code: String? {
            switch self {
            case .system: nil
            case .chinese: "zh-Hans"
            case .english: "en"
            }
        }
    }

    @Published private(set) var language: Language
    @Published private(set) var locale: Locale

    private init() {
        let stored = UserDefaults.standard.string(forKey: Self.storageKey) ?? ""
        let initial = Language(rawValue: stored) ?? .system
        language = initial
        locale = Self.locale(for: initial)
        LanguageBundleOverride.apply(code: initial.code)
    }

    func select(_ new: Language) {
        language = new
        locale = Self.locale(for: new)
        UserDefaults.standard.set(new.rawValue, forKey: Self.storageKey)
        // Mirror to AppleLanguages so the choice also survives a real relaunch.
        if let code = new.code {
            UserDefaults.standard.set([code], forKey: "AppleLanguages")
        } else {
            UserDefaults.standard.removeObject(forKey: "AppleLanguages")
        }
        LanguageBundleOverride.apply(code: new.code)
    }

    private static func locale(for language: Language) -> Locale {
        if let code = language.code {
            return Locale(identifier: code)
        }
        return Locale(identifier: Locale.preferredLanguages.first ?? "en")
    }
}

private let originalMainBundleClass: AnyClass = object_getClass(Bundle.main) ?? Bundle.self

private final class ForcedLanguageBundle: Bundle {
    override func localizedString(forKey key: String, value: String?, table tableName: String?) -> String {
        if let target = LanguageBundleOverride.activeBundle {
            return target.localizedString(forKey: key, value: value, table: tableName)
        }
        return super.localizedString(forKey: key, value: value, table: tableName)
    }
}

enum LanguageBundleOverride {
    fileprivate static var activeBundle: Bundle?

    static func apply(code: String?) {
        // Touch the captured class first so it is recorded before any mutation.
        let original = originalMainBundleClass
        guard let code else {
            activeBundle = nil
            object_setClass(Bundle.main, original)
            return
        }
        guard
            let path = Bundle.main.path(forResource: code, ofType: "lproj"),
            let bundle = Bundle(path: path)
        else {
            activeBundle = nil
            return
        }
        activeBundle = bundle
        object_setClass(Bundle.main, ForcedLanguageBundle.self)
    }
}
#endif
