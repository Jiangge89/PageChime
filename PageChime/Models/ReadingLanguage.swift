import Foundation
import NaturalLanguage

/// The language a book is read aloud in. Everything that differs between
/// languages lives in `profile`, so adding one means a case here and its
/// profile (plus, optionally, keywords in `TriggerLibrary`); the rest of the
/// app reads the profile's properties instead of comparing cases.
///
/// The raw value goes to the server and into saved books, so it never changes.
enum ReadingLanguage: String, CaseIterable, Identifiable, Codable {
    case english = "en"
    /// Mandarin, Simplified characters.
    case chinese = "zh"
    /// Mandarin, Traditional characters (Taiwan, and Traditional books anywhere).
    case traditionalChinese = "zh-Hant"
    /// Cantonese, Traditional characters (Hong Kong, Macau, overseas).
    case cantonese = "yue"
    // book-centered-design 8.2, step 2. No keyword library yet (8.3): they
    // rely on photographed books, shared plans and AI.
    case spanish = "es"
    case french = "fr"
    case german = "de"
    case japanese = "ja"
    case korean = "ko"
    case portuguese = "pt"

    var id: String { rawValue }

    struct Profile {
        /// Shown in the language pickers, in the language itself.
        let displayName: String
        /// Short label for the language button on the home screen.
        let shortLabel: String
        /// Speech recognition locales, most preferred first.
        let speechLocales: [String]
        /// When none of those is available, any locale with this language
        /// code will do (nil for Chinese: "zh" is Mandarin or Cantonese).
        let speechFallbackCode: String?
        /// Vision text recognition languages, most preferred first.
        let visionLanguages: [String]
        /// Written without spaces: split into characters, not words.
        let isCharacterBased: Bool
        /// Written in Chinese characters. Matching folds Traditional to
        /// Simplified on both sides, so either script matches either.
        let isChinese: Bool
        /// Written in Traditional characters (and recognized as such), so
        /// hints are given Traditional.
        let writesTraditional: Bool
        /// Keys into `TriggerEntry.keywords` / `excludePatterns`, in order.
        let keywordKeys: [String]
        /// Words before a keyword that mean it isn't happening ("no frog").
        let negations: [String]
        /// How far before a keyword to look for a negation, in characters.
        let negationWindow: Int
        let nlLanguage: NLLanguage
        /// For dates in book titles.
        let localeIdentifier: String
        /// The page's own phrases help recognition as hints. Measured in
        /// Chinese: they helped nothing and once cut a transcript short.
        let pagePhraseHints: Bool
        /// Spelling dictionary for spotting made-up words, if there is one.
        let spellCheckLanguage: String?
        /// Has a keyword list of its own, so reading without photos plays
        /// sounds the moment they're named. Languages without one have a few
        /// starter words only (`StarterKeywords`); their sounds wait for AI.
        var hasKeywordLibrary = true
        /// Accents are dropped before comparing (canción, cancion): photos
        /// and speech don't always agree on them.
        var foldsAccents = false
        /// Full-width letters and half-width kana made ordinary (NFKC)
        /// before comparing.
        var foldsWidth = false
        /// Negations only count at the start of a word, so "no " isn't
        /// found inside "sonó un trueno".
        var negationsStartWords = false
        /// Words take endings of any length (Korean particles: 강아지가,
        /// 강아지는), so a keyword may be followed by more letters.
        var keywordsTakeAnyEnding = false
        /// Speech recognition locales are tried with the phone's own region
        /// first (es-MX in Mexico, fr-CA in Canada, pt-PT in Portugal).
        var prefersDeviceRegion = false
        /// Starts a book's name when it has no words to name it by.
        var photographedLabel = "Photographed "
    }

    var profile: Profile {
        switch self {
        case .english: return Self.englishProfile
        case .chinese: return Self.simplifiedProfile
        case .traditionalChinese: return Self.traditionalProfile
        case .cantonese: return Self.cantoneseProfile
        case .spanish: return Self.spanishProfile
        case .french: return Self.frenchProfile
        case .german: return Self.germanProfile
        case .japanese: return Self.japaneseProfile
        case .korean: return Self.koreanProfile
        case .portuguese: return Self.portugueseProfile
        }
    }

    private static let englishProfile = Profile(
        displayName: "English",
        shortLabel: "EN",
        speechLocales: ["en-US", "en-GB", "en-SG", "en-AU", "en"],
        speechFallbackCode: "en",
        visionLanguages: ["en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["en"],
        negations: ["not ", " not", "n't ", "never ", "without ", "no "],
        negationWindow: 15,
        nlLanguage: .english,
        localeIdentifier: "en_US",
        pagePhraseHints: true,
        spellCheckLanguage: "en_US"
    )

    private static let mandarinNegations = ["没有", "不会", "不是", "不", "没", "别", "无"]

    private static let simplifiedProfile = Profile(
        displayName: "简体中文",
        shortLabel: "简体",
        speechLocales: ["zh-CN", "zh_CN", "zh-Hans-CN", "zh-Hans", "zh-SG", "zh_SG", "zh-TW"],
        speechFallbackCode: nil,
        visionLanguages: ["zh-Hans", "en-US"],
        isCharacterBased: true,
        isChinese: true,
        writesTraditional: false,
        keywordKeys: ["zh"],
        negations: mandarinNegations,
        negationWindow: 5,
        nlLanguage: .simplifiedChinese,
        localeIdentifier: "zh_CN",
        pagePhraseHints: false,
        spellCheckLanguage: nil,
        photographedLabel: "拍于 "
    )

    private static let traditionalProfile = Profile(
        displayName: "繁體中文",
        shortLabel: "繁體",
        // zh-TW is Mandarin (Taiwan). Mainland Mandarin is the last resort:
        // it writes Simplified, which matching folds anyway.
        speechLocales: ["zh-TW", "zh_TW", "zh-Hant-TW", "zh-CN"],
        speechFallbackCode: nil,
        visionLanguages: ["zh-Hant", "en-US"],
        isCharacterBased: true,
        isChinese: true,
        writesTraditional: true,
        keywordKeys: ["zh", "zh-Hant"],
        negations: mandarinNegations,
        negationWindow: 5,
        nlLanguage: .traditionalChinese,
        localeIdentifier: "zh_TW",
        pagePhraseHints: false,
        spellCheckLanguage: nil,
        photographedLabel: "拍於 "
    )

    private static let cantoneseProfile = Profile(
        displayName: "粵語（廣東話）",
        shortLabel: "粵語",
        // zh-HK is Cantonese (Hong Kong) and writes Traditional; yue-CN is
        // Cantonese writing Simplified. Never Mandarin: it can't follow Cantonese.
        speechLocales: ["zh-HK", "zh_HK", "yue-CN", "yue_CN"],
        speechFallbackCode: nil,
        visionLanguages: ["zh-Hant", "en-US"],
        isCharacterBased: true,
        isChinese: true,
        writesTraditional: true,
        keywordKeys: ["zh", "yue"],
        // 唔 not, 冇 there's no, 未 not yet.
        negations: mandarinNegations + ["唔", "冇", "未"],
        negationWindow: 5,
        nlLanguage: .traditionalChinese,
        localeIdentifier: "zh_HK",
        pagePhraseHints: false,
        spellCheckLanguage: nil,
        photographedLabel: "拍於 "
    )

    // Negations are written without accents: they're compared with text
    // whose accents were dropped.

    private static let spanishProfile = Profile(
        displayName: "Español",
        shortLabel: "ES",
        speechLocales: ["es-ES", "es-MX", "es-US", "es-419", "es-CO", "es-CL", "es-AR"],
        speechFallbackCode: "es",
        visionLanguages: ["es-ES", "en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["es"],
        negations: ["no ", "sin ", "ningun ", "ninguna ", "nunca "],
        negationWindow: 15,
        nlLanguage: .spanish,
        localeIdentifier: "es_ES",
        pagePhraseHints: true,
        spellCheckLanguage: "es_ES",
        hasKeywordLibrary: false,
        foldsAccents: true,
        negationsStartWords: true,
        prefersDeviceRegion: true,
        photographedLabel: "Fotografiado el "
    )

    private static let frenchProfile = Profile(
        displayName: "Français",
        shortLabel: "FR",
        speechLocales: ["fr-FR", "fr-CA", "fr-BE", "fr-CH"],
        speechFallbackCode: "fr",
        visionLanguages: ["fr-FR", "en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["fr"],
        negations: ["pas de ", "pas d'", "sans ", "aucun ", "aucune ", "jamais "],
        negationWindow: 15,
        nlLanguage: .french,
        localeIdentifier: "fr_FR",
        pagePhraseHints: true,
        spellCheckLanguage: "fr_FR",
        hasKeywordLibrary: false,
        foldsAccents: true,
        negationsStartWords: true,
        prefersDeviceRegion: true,
        photographedLabel: "Photographié le "
    )

    private static let germanProfile = Profile(
        displayName: "Deutsch",
        shortLabel: "DE",
        speechLocales: ["de-DE", "de-AT", "de-CH"],
        speechFallbackCode: "de",
        visionLanguages: ["de-DE", "en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["de"],
        negations: ["kein ", "keine ", "keinen ", "nicht ", "ohne ", "nie "],
        negationWindow: 15,
        nlLanguage: .german,
        localeIdentifier: "de_DE",
        pagePhraseHints: true,
        spellCheckLanguage: "de_DE",
        hasKeywordLibrary: false,
        foldsAccents: true,
        negationsStartWords: true,
        prefersDeviceRegion: true,
        photographedLabel: "Fotografiert am "
    )

    private static let japaneseProfile = Profile(
        displayName: "日本語",
        shortLabel: "日本語",
        speechLocales: ["ja-JP"],
        speechFallbackCode: "ja",
        // Japanese books mix kanji, kana and the odd English word.
        visionLanguages: ["ja-JP", "en-US"],
        isCharacterBased: true,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["ja"],
        // Japanese negates after the word (犬はいない), which a window
        // before it can't see.
        negations: [],
        negationWindow: 5,
        nlLanguage: .japanese,
        localeIdentifier: "ja_JP",
        // Like Chinese: without spaces, page phrases are long runs of
        // characters, and in Chinese they didn't help.
        pagePhraseHints: false,
        spellCheckLanguage: nil,
        hasKeywordLibrary: false,
        foldsWidth: true,
        photographedLabel: "撮影 "
    )

    private static let koreanProfile = Profile(
        displayName: "한국어",
        shortLabel: "한국어",
        speechLocales: ["ko-KR"],
        speechFallbackCode: "ko",
        visionLanguages: ["ko-KR", "en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["ko"],
        // Korean negates after the noun too (강아지가 없어요).
        negations: [],
        negationWindow: 10,
        nlLanguage: .korean,
        localeIdentifier: "ko_KR",
        pagePhraseHints: true,
        spellCheckLanguage: nil,
        hasKeywordLibrary: false,
        keywordsTakeAnyEnding: true,
        photographedLabel: "촬영 "
    )

    private static let portugueseProfile = Profile(
        displayName: "Português",
        shortLabel: "PT",
        speechLocales: ["pt-BR", "pt-PT"],
        speechFallbackCode: "pt",
        visionLanguages: ["pt-BR", "en-US"],
        isCharacterBased: false,
        isChinese: false,
        writesTraditional: false,
        keywordKeys: ["pt"],
        negations: ["nao ", "sem ", "nenhum ", "nenhuma ", "nunca "],
        negationWindow: 15,
        nlLanguage: .portuguese,
        localeIdentifier: "pt_BR",
        pagePhraseHints: true,
        spellCheckLanguage: "pt_BR",
        hasKeywordLibrary: false,
        foldsAccents: true,
        negationsStartWords: true,
        prefersDeviceRegion: true,
        photographedLabel: "Fotografado em "
    )

    // Shorthands for the profile's most used properties.
    var displayName: String { profile.displayName }
    var speechLocales: [String] { profile.speechLocales }
    var isCharacterBased: Bool { profile.isCharacterBased }
    var isChinese: Bool { profile.isChinese }

    /// Speech locales to try, in order: with the phone's region first where
    /// the language prefers it, so a Mexican family is heard as es-MX.
    func preferredSpeechLocales(region: String? = Locale.current.region?.identifier) -> [String] {
        let locales = profile.speechLocales
        guard profile.prefersDeviceRegion, let region else { return locales }
        let local = locales.filter { $0.hasSuffix("-" + region) || $0.hasSuffix("_" + region) }
        return local + locales.filter { !local.contains($0) }
    }

    /// Text folded for comparing, the same way the server folds it
    /// (`fold` in backend/src/shared.ts): accents dropped, widths made
    /// ordinary, where the language does that. Not Chinese script folding,
    /// which only matching does (`SoundCache.normalize`).
    func folded(_ text: String) -> String {
        var result = text
        // Foundation's NFKC leaves half-width ｶﾞ as カ and a combining mark;
        // composing again gives ガ, as JavaScript's NFKC does.
        if profile.foldsWidth { result = result.precomposedStringWithCompatibilityMapping.precomposedStringWithCanonicalMapping }
        if profile.foldsAccents { result = Accents.strip(result) }
        return result
    }
}

/// Accents and other combining marks.
enum Accents {
    /// Without combining marks, one character for one, so positions in the
    /// text stay the same ("aulló" → "aullo"). A character that is only a
    /// mark stays as it is.
    static func strip(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.value >= 0xC0 }) else { return text }
        return String(text.map { character -> Character in
            let scalars = String(character).decomposedStringWithCanonicalMapping.unicodeScalars
                .filter { $0.properties.generalCategory != .nonspacingMark }
            let stripped = String(String.UnicodeScalarView(scalars)).precomposedStringWithCanonicalMapping
            return stripped.count == 1 ? Character(stripped) : character
        })
    }
}

/// Simplified and Traditional Chinese characters.
enum ChineseScript {
    private static let toSimplified = StringTransform(rawValue: "Hant-Hans")
    private static let toTraditional = StringTransform(rawValue: "Hans-Hant")

    /// Traditional characters turned Simplified, one character for one, so
    /// positions in the text stay the same. Text that's already Simplified
    /// (or not Chinese) comes back unchanged.
    static func fold(_ text: String) -> String {
        guard text.unicodeScalars.contains(where: { $0.value >= 0x3400 }) else { return text }
        if let cached = cache.value(for: text) { return cached }
        let whole = text.applyingTransform(toSimplified, reverse: false) ?? text
        let result: String
        if whole.count == text.count {
            result = whole
        } else {
            // A transform that merged or split characters: go one by one.
            result = String(text.map { character -> Character in
                let folded = String(character).applyingTransform(toSimplified, reverse: false) ?? String(character)
                return folded.count == 1 ? Character(folded) : character
            })
        }
        cache.store(result, for: text)
        return result
    }

    /// Simplified characters written Traditional, for speech recognition
    /// hints. Not always the right character (发 is 發 or 髮), which only
    /// makes a hint less useful.
    static func traditional(_ text: String) -> String {
        text.applyingTransform(toTraditional, reverse: false) ?? text
    }

    /// The last few texts folded: the keyword path folds the same growing
    /// transcript tail on every partial result.
    private static let cache = FoldCache()

    private final class FoldCache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [(String, String)] = []

        func value(for key: String) -> String? {
            lock.lock()
            defer { lock.unlock() }
            return entries.first { $0.0 == key }?.1
        }

        func store(_ value: String, for key: String) {
            lock.lock()
            defer { lock.unlock() }
            entries.append((key, value))
            if entries.count > 16 { entries.removeFirst() }
        }
    }
}
