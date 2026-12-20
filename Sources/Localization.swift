import Foundation

/// In-app localization with a language override.
/// "system" follows macOS preferences; English is the fallback.
enum L10n {
    struct Language { let code: String; let name: String }

    /// Native names, so each one is readable whatever language is active.
    static let languages: [Language] = [
        .init(code: "en", name: "English"),
        .init(code: "sr-Latn", name: "Srpski"),
        .init(code: "de", name: "Deutsch"),
        .init(code: "fr", name: "Français"),
        .init(code: "es", name: "Español"),
        .init(code: "it", name: "Italiano"),
        .init(code: "ru", name: "Русский"),
    ]

    nonisolated(unsafe) private(set) static var bundle: Bundle = .main
    nonisolated(unsafe) private static var fallback: Bundle = bundle(for: "en") ?? .main

    static func apply(_ setting: String) {
        let code = setting == "system" ? systemLanguage() : setting
        bundle = bundle(for: code) ?? fallback
    }

    static func systemLanguage() -> String {
        Bundle.preferredLocalizations(from: languages.map(\.code),
                                      forPreferences: Locale.preferredLanguages).first ?? "en"
    }

    static func string(_ key: String) -> String {
        let english = fallback.localizedString(forKey: key, value: key, table: nil)
        return bundle.localizedString(forKey: key, value: english, table: nil)
    }

    private static func bundle(for code: String) -> Bundle? {
        Bundle.main.path(forResource: code, ofType: "lproj").flatMap(Bundle.init(path:))
    }
}

func tr(_ key: String) -> String { L10n.string(key) }
func tr(_ key: String, _ args: CVarArg...) -> String { String(format: L10n.string(key), arguments: args) }
