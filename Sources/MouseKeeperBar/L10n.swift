import Foundation

/// Small wrapper around the app bundle's localized strings. Using format keys
/// (rather than string concatenation) keeps English and Chinese placeholders in
/// sync; tests/localization.swift enforces the key/format parity.
enum L10n {
    static func string(_ key: String) -> String {
        NSLocalizedString(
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
}
