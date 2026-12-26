import XCTest
@testable import PageChime

/// The UI text in Localizable.xcstrings, in the app's language.
final class LocalizationTests: XCTestCase {
    private func bundle(_ localization: String) throws -> Bundle {
        let app = Bundle(for: ReadingSessionViewModel.self)
        let path = try XCTUnwrap(app.path(forResource: localization, ofType: "lproj"), "No \(localization) in the app")
        return try XCTUnwrap(Bundle(path: path))
    }

    func testTheAppIsTranslatedIntoSimplifiedAndTraditionalChinese() throws {
        XCTAssertEqual(try bundle("zh-Hans").localizedString(forKey: "Settings", value: nil, table: nil), "设置")
        XCTAssertEqual(try bundle("zh-Hant").localizedString(forKey: "Settings", value: nil, table: nil), "設定")
        XCTAssertEqual(try bundle("zh-Hant").localizedString(forKey: "Read without photographing", value: nil, table: nil), "不拍書，直接讀")
    }

    func testFormatsKeepTheirArguments() throws {
        let format = try bundle("zh-Hant").localizedString(forKey: "Page %lld", value: nil, table: nil)
        XCTAssertEqual(String(format: format, 3), "第 3 頁")
    }

    /// Plural words come from the catalog's plural variations, so each
    /// language says "1 minute" its own way, and Chinese has a single form.
    func testPluralsInEachLanguage() throws {
        func say(_ key: String, _ count: Int, in localization: String) throws -> String {
            let format = try bundle(localization).localizedString(forKey: key, value: nil, table: nil)
            return String.localizedStringWithFormat(format, count)
        }
        XCTAssertEqual(try say("%lld minutes", 1, in: "en"), "1 minute")
        XCTAssertEqual(try say("%lld minutes", 5, in: "en"), "5 minutes")
        XCTAssertEqual(try say("%lld minutes", 5, in: "zh-Hans"), "5 分钟")
        XCTAssertEqual(try say("%lld minutes", 1, in: "es"), "1 minuto")
        XCTAssertEqual(try say("%lld minutes", 5, in: "de"), "5 Minuten")
        XCTAssertEqual(try say("%lld books", 3, in: "zh-Hant"), "3 本書")
        XCTAssertEqual(try say("%lld stars", 1, in: "fr"), "1 étoile")
        XCTAssertEqual(try say("%lld pages ready", 12, in: "zh-Hans"), "12 页已就绪")
        XCTAssertEqual(try say("%lld sounds", 30, in: "zh-Hans"), "共 30 个音效")
        let reversed = try bundle("zh-Hant").localizedString(forKey: "%lld of %lld sounds on this page", value: nil, table: nil)
        XCTAssertEqual(String(format: reversed, 2, 5), "這一頁 5 個音效，已響 2 個")
        let japanese = try bundle("ja").localizedString(forKey: "%lld of %lld sounds on this page", value: nil, table: nil)
        XCTAssertEqual(String(format: japanese, 2, 5), "このページの効果音 5個中 2個")
    }

    /// Counted sentences are one catalog string each, so no English word is
    /// pasted into another language and "1 family" agrees with its count.
    func testCountedSentencesAgreeInEachLanguage() throws {
        func say(_ key: String, in localization: String, _ arguments: CVarArg...) throws -> String {
            let format = try bundle(localization).localizedString(forKey: key, value: nil, table: nil)
            return String(format: format, locale: Locale(identifier: localization), arguments: arguments)
        }
        let families = "%lld families helped make this book better"
        XCTAssertEqual(try say(families, in: "en", 1), "1 family helped make this book better")
        XCTAssertEqual(try say(families, in: "en", 3), "3 families helped make this book better")
        XCTAssertEqual(try say(families, in: "es", 1), "1 familia ayudó a mejorar este libro")
        XCTAssertEqual(try say(families, in: "zh-Hans", 3), "3 个家庭帮这本书变得更好")
        XCTAssertEqual(try say("%lld people", in: "en", 1), "1 person")
        XCTAssertEqual(try say("%lld people", in: "de", 2), "2 Personen")
        XCTAssertEqual(try say("%lld invites not used yet", in: "en", 1), "1 invite not used yet")
        let invited = "%@ invited you to a family of %lld."
        XCTAssertEqual(try say(invited, in: "en", "Ana", 1), "Ana invited you to a family of 1.")
        XCTAssertEqual(try say(invited, in: "de", "Ana", 1), "Ana hat dich in eine Familie mit 1 Person eingeladen.")
        XCTAssertEqual(try say(invited, in: "pt", "Ana", 4), "Ana convidou você para uma família de 4 pessoas.")
    }

    /// Stage K: machine translations, reviewed in December 2026.
    func testTheAppIsTranslatedIntoTheNewReadingLanguages() throws {
        let settings = ["es": "Ajustes", "fr": "Réglages", "de": "Einstellungen", "ja": "設定", "ko": "설정", "pt": "Ajustes"]
        for (localization, expected) in settings {
            XCTAssertEqual(try bundle(localization).localizedString(forKey: "Settings", value: nil, table: nil), expected, localization)
        }
        let format = try bundle("ko").localizedString(forKey: "Least effective in %@: no keyword list yet, so most sounds wait for AI and come late", value: nil, table: nil)
        XCTAssertEqual(String(format: format, "한국어"), "한국어에서는 효과가 가장 낮아요: 아직 키워드 목록이 없어서 대부분의 소리가 AI를 기다려 늦게 나요")
        XCTAssertEqual(try bundle("de").localizedString(forKey: "Dog bark", value: nil, table: nil), "Hundebellen")
    }

    private func keys(_ localization: String) throws -> Set<String> {
        let lproj = try bundle(localization)
        var keys = Set<String>()
        for (name, type) in [("Localizable", "strings"), ("Localizable", "stringsdict")] {
            if let path = lproj.path(forResource: name, ofType: type), let table = NSDictionary(contentsOfFile: path) {
                keys.formUnion(table.allKeys.compactMap { $0 as? String })
            }
        }
        return keys
    }

    /// Every language has every string the Chinese has: none shows English
    /// (accounts, families, subscription and improvement used to).
    func testEveryLanguageHasEveryString() throws {
        let reference = try keys("zh-Hans")
        XCTAssertGreaterThan(reference.count, 400)
        for localization in ["zh-Hant", "es", "fr", "de", "ja", "ko", "pt"] {
            let missing = reference.subtracting(try keys(localization))
            XCTAssertTrue(missing.isEmpty, "\(localization) is missing \(missing.sorted().prefix(10))")
        }
        let samples = [
            ("de", "Delete your account?", "Dein Konto löschen?"),
            ("ja", "Create a family", "家族を作成"),
            ("es", "Improve books after reading", "Mejorar los libros tras leer"),
            ("ko", "Manage subscription", "구독 관리"),
            ("fr", "Speech recognition stopped responding.", "La reconnaissance vocale ne répond plus."),
        ]
        for (localization, key, expected) in samples {
            XCTAssertEqual(try bundle(localization).localizedString(forKey: key, value: nil, table: nil), expected, localization)
        }
    }

    /// Picking a reading language switches the app's text, unless a language
    /// was fixed in Settings.
    func testTheAppSwitchesWithTheReadingLanguage() {
        let defaults = UserDefaults.standard
        let keys = ["AppleLanguages", "fixedAppLanguage", "readingLanguage"]
        let domain = Bundle.main.bundleIdentifier.flatMap(defaults.persistentDomain(forName:)) ?? [:]
        let before = AppLanguage.current
        defer {
            AppLanguage.show(before)
            for key in keys { defaults.set(domain[key], forKey: key) }
        }
        defaults.removeObject(forKey: "fixedAppLanguage")

        for language in ReadingLanguage.allCases {
            XCTAssertTrue(AppLanguage.all.contains(language.appLocalization), language.rawValue)
        }
        let settings = ["Settings", "设置", "設定", "設定", "Ajustes", "Réglages", "Einstellungen", "設定", "설정", "Ajustes"]
        for (language, expected) in zip(ReadingLanguage.allCases, settings) {
            AppLanguage.picked(language)
            XCTAssertEqual(String(localized: "Settings"), expected, language.rawValue)
            XCTAssertEqual(AppLanguage.startingReadingLanguage, language, "Remembered")
            XCTAssertEqual(defaults.stringArray(forKey: "AppleLanguages")?.first?.hasPrefix(language.appLocalization), true, "For the next launch")
        }

        // Plurals and arguments go through the switched language too.
        AppLanguage.picked(.german)
        XCTAssertEqual(String(localized: "\(1) minutes"), "1 Minute")
        XCTAssertEqual(String(localized: "\(5) minutes"), "5 Minuten")
        XCTAssertEqual(SoundName.display("wolf_howl"), "Wolfsgeheul")
        XCTAssertEqual(SoundName.scene("forest_ambience"), "Wald")
        XCTAssertEqual(PaywallView.privacyURL.absoluteString, "https://pagechime.cliffdao.com/de/privacy/")

        AppLanguage.fix("fr", reading: .german)
        AppLanguage.picked(.chinese)
        XCTAssertEqual(String(localized: "Settings"), "Réglages")
        AppLanguage.fix(nil, reading: .chinese)
        XCTAssertEqual(String(localized: "Settings"), "设置")

        AppLanguage.picked(.english)
        XCTAssertEqual(PaywallView.supportURL.absoluteString, "https://pagechime.cliffdao.com/support/")
        XCTAssertEqual(SoundName.display("wolf_howl"), "Wolf howl")
        XCTAssertEqual(SoundName.display("rain_light"), "Light rain")
        XCTAssertEqual(SoundName.display("a_new_sound"), "A new sound", "Not named yet")
        XCTAssertEqual(SoundName.scene("night_ambience"), "Night")
    }

    /// Before anything is picked, a phone reads in its own language.
    func testTheFirstReadingLanguageIsThePhones() {
        XCTAssertEqual(AppLanguage.readingLanguage(for: "zh-Hans"), .chinese)
        XCTAssertEqual(AppLanguage.readingLanguage(for: "zh-Hant"), .traditionalChinese)
        XCTAssertEqual(AppLanguage.readingLanguage(for: "pt"), .portuguese)
        XCTAssertEqual(AppLanguage.readingLanguage(for: "en"), .english)
    }

    func testCopyNotYetInTheCatalogFollowsTheAppLanguage() {
        XCTAssertEqual(Copy.language(for: "en"), .english)
        // Languages with the whole UI in the catalog fall back to English for the rest.
        XCTAssertEqual(Copy.language(for: "de"), .english)
        XCTAssertEqual(Copy.language(for: "zh-Hans"), .simplifiedChinese)
        XCTAssertEqual(Copy.language(for: "zh-Hant"), .traditionalChinese)
        XCTAssertEqual(Copy.language(for: "zh_TW"), .traditionalChinese)
        XCTAssertEqual(Copy.language(for: "zh-HK"), .traditionalChinese)
    }
}
