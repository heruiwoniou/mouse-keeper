import Foundation

/// The UI language preference. `.system` follows the macOS preferred language;
/// the other cases override it without restarting the app.
enum AppLanguage: String, CaseIterable, Sendable {
    case system
    case english = "en"
    case simplifiedChinese = "zh-Hans"

    static let defaultsKey = "MouseKeeperUILanguage"

    static var current: AppLanguage {
        load(from: .standard)
    }

    static func load(from defaults: UserDefaults) -> AppLanguage {
        guard let raw = defaults.string(forKey: defaultsKey),
              let language = AppLanguage(rawValue: raw)
        else {
            return .system
        }
        return language
    }

    static func set(
        _ language: AppLanguage,
        in defaults: UserDefaults = .standard
    ) {
        if language == .system {
            defaults.removeObject(forKey: defaultsKey)
        } else {
            defaults.set(language.rawValue, forKey: defaultsKey)
        }
    }
}

/// Small wrapper around the app bundle's localized strings. Using format keys
/// (rather than string concatenation) keeps English and Chinese placeholders in
/// sync; tests/localization.swift enforces the key/format parity.
///
/// When the user picks a language, the matching `.lproj` table is loaded
/// directly so the menu can switch immediately. `.system` keeps the normal
/// `NSLocalizedString` lookup against `Bundle.main`.
enum L10n {
    static func string(_ key: String) -> String {
        if let value = overrideValue(for: key) {
            return value
        }
        return NSLocalizedString(
            key,
            tableName: nil,
            bundle: .main,
            value: key,
            comment: ""
        )
    }

    static func format(_ key: String, _ arguments: CVarArg...) -> String {
        String(format: string(key), arguments: arguments)
    }

    /// Testable lookup against a specific bundle. The app uses `string(_:)`;
    /// tests/language.swift builds a temporary bundle and calls this directly.
    static func string(
        _ key: String,
        language: AppLanguage,
        bundle: Bundle
    ) -> String {
        if let value = value(for: key, language: language, bundle: bundle) {
            return value
        }
        return NSLocalizedString(
            key,
            tableName: nil,
            bundle: bundle,
            value: key,
            comment: ""
        )
    }

    private static func overrideValue(for key: String) -> String? {
        let language = AppLanguage.current
        guard language != .system else { return nil }
        return value(for: key, language: language, bundle: .main)
    }

    private static func value(
        for key: String,
        language: AppLanguage,
        bundle: Bundle
    ) -> String? {
        guard language != .system else { return nil }
        return cache.table(for: language, bundle: bundle)?[key]
    }

    private static let cache = LocalizationCache()
}

private final class LocalizationCache: @unchecked Sendable {
    private let lock = NSLock()
    private var language: AppLanguage?
    private var bundlePath: String?
    private var table: [String: String]?

    func table(for language: AppLanguage, bundle: Bundle) -> [String: String]? {
        lock.lock()
        defer { lock.unlock() }

        let bundlePath = bundle.bundlePath
        if self.language == language,
           self.bundlePath == bundlePath,
           let table
        {
            return table
        }

        guard let path = bundle.path(
            forResource: language.rawValue,
            ofType: "lproj"
        ),
            let localizationBundle = Bundle(path: path),
            let stringsPath = localizationBundle.path(
                forResource: "Localizable",
                ofType: "strings"
            ),
            let table = NSDictionary(contentsOfFile: stringsPath)
                as? [String: String]
        else {
            return nil
        }

        self.language = language
        self.bundlePath = bundlePath
        self.table = table
        return table
    }
}
