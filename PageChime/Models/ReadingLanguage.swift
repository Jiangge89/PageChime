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
    }

    var profile: Profile {
        switch self {
        case .english: return Self.englishProfile
        case .chinese: return Self.simplifiedProfile
        case .traditionalChinese: return Self.traditionalProfile
        case .cantonese: return Self.cantoneseProfile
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
        spellCheckLanguage: nil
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
        spellCheckLanguage: nil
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
        spellCheckLanguage: nil
    )

    // Shorthands for the profile's most used properties.
    var displayName: String { profile.displayName }
    var speechLocales: [String] { profile.speechLocales }
    var isCharacterBased: Bool { profile.isCharacterBased }
    var isChinese: Bool { profile.isChinese }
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
