import Foundation
import os

/// The language of the app's own text. It switches with the reading language
/// (picking Español turns the whole app Spanish), unless the family fixed
/// another one in Settings: a German-speaking home may read Chinese books.
///
/// The switch shows at once. It's also written where iOS keeps the app's
/// language (its page in iPhone Settings), so what iOS itself shows, like
/// permission questions and Apple's own sheets, follows from the next launch.
enum AppLanguage {
    /// The localizations in the app, as named in the catalog.
    static let all = ["en", "zh-Hans", "zh-Hant", "es", "fr", "de", "ja", "ko", "pt"]

    private struct Current {
        let localization: String
        let bundle: Bundle
        let locale: Locale

        init(_ localization: String) {
            self.localization = localization
            bundle = Bundle.main.path(forResource: localization, ofType: "lproj").flatMap(Bundle.init(path:)) ?? .main
            // The phone's region stays, for the order of dates.
            var parts = Locale.Components(identifier: localization)
            parts.region = Locale.current.region
            locale = Locale(components: parts)
        }
    }

    private static let state = OSAllocatedUnfairLock(
        uncheckedState: Current(Bundle.main.preferredLocalizations.first ?? "en"))

    static var current: String { state.withLockUnchecked { $0.localization } }
    static var bundle: Bundle { state.withLockUnchecked { $0.bundle } }
    static var locale: Locale { state.withLockUnchecked { $0.locale } }

    private static let fixedKey = "fixedAppLanguage"
    private static let readingKey = "readingLanguage"

    /// The app language picked in Settings; nil switches with the reading language.
    static var fixed: String? { UserDefaults.standard.string(forKey: fixedKey) }

    /// The reading language to start with: the last one picked, or at first
    /// the one that goes with the phone's.
    static var startingReadingLanguage: ReadingLanguage {
        UserDefaults.standard.string(forKey: readingKey).flatMap(ReadingLanguage.init(rawValue:)) ?? readingLanguage(for: current)
    }

    static func readingLanguage(for localization: String) -> ReadingLanguage {
        ReadingLanguage.allCases.first { $0.appLocalization == localization } ?? .english
    }

    /// A reading language was picked: remember it, and switch the app with it.
    static func picked(_ language: ReadingLanguage) {
        UserDefaults.standard.set(language.rawValue, forKey: readingKey)
        if fixed == nil { show(language.appLocalization) }
    }

    /// An app language was picked in Settings, or nil to go with `reading`.
    static func fix(_ localization: String?, reading: ReadingLanguage) {
        UserDefaults.standard.set(localization, forKey: fixedKey)
        show(localization ?? reading.appLocalization)
    }

    static func show(_ localization: String) {
        guard localization != current else { return }
        let next = Current(localization)
        state.withLockUnchecked { $0 = next }
        let others = (UserDefaults.standard.stringArray(forKey: "AppleLanguages") ?? []).filter { $0 != localization }
        UserDefaults.standard.set([localization] + others, forKey: "AppleLanguages")
    }
}

extension ReadingLanguage {
    /// The app's text that goes with this language.
    var appLocalization: String {
        switch self {
        case .chinese: return "zh-Hans"
        case .traditionalChinese, .cantonese: return "zh-Hant"
        default: return rawValue
        }
    }
}

extension String {
    /// Every `String(localized:)` in the app comes here rather than to
    /// Foundation's, which only knows the language the app was launched in.
    init(localized key: String.LocalizationValue) {
        self.init(localized: key, table: nil, bundle: AppLanguage.bundle, locale: AppLanguage.locale, comment: nil)
    }
}
