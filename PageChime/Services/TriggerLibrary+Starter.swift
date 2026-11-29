import Foundation

/// A few words in the reading languages that have no keyword list yet
/// (book-centered-design 8.3: Spanish, French, German, Japanese, Korean,
/// Portuguese). Only the onboarding demo's three sounds, so the demo answers
/// at once and offline; every other sound in these languages comes from
/// photographed books, shared plans and AI.
///
/// Written as speech recognition writes them (Japanese: kanji and kana both).
/// Accents may be left on: they're dropped on both sides before comparing.
/// Korean words take particles (강아지가), so these match with any ending,
/// and none is short enough to start another word (no 개: 개구리 is a frog,
/// no 비: 비행기 is a plane).
enum StarterKeywords {
    /// By sound id, then keyword key.
    static let table: [String: [String: [String]]] = [
        "dog_bark": [
            "es": ["perro", "perrito", "ladró", "ladra", "guau"],
            "fr": ["chien", "chiot", "aboya", "aboie", "ouaf"],
            "de": ["hund", "hündchen", "bellte", "bellt", "wau"],
            "ja": ["犬", "いぬ", "イヌ", "ワンワン", "わんわん"],
            "ko": ["강아지", "멍멍"],
            "pt": ["cachorro", "cão", "latiu", "late", "au au"],
        ],
        "thunder": [
            "es": ["trueno", "truenos", "tronó"],
            "fr": ["tonnerre"],
            "de": ["donner", "donnerte"],
            "ja": ["雷", "かみなり", "カミナリ", "ゴロゴロ"],
            "ko": ["천둥", "우르릉", "쾅쾅"],
            "pt": ["trovão", "trovões", "trovejou"],
        ],
        "rain_light": [
            "es": ["lluvia", "llover", "llueve", "llovía"],
            "fr": ["pluie", "pleut", "pleuvoir", "pleuvait"],
            "de": ["regen", "regnen", "regnet", "regnete"],
            "ja": ["雨"],
            "ko": ["비가", "빗방울", "빗소리"],
            "pt": ["chuva", "chover", "chove", "chovia"],
        ],
    ]

    static func adding(to entry: TriggerEntry) -> TriggerEntry {
        guard let words = table[entry.soundID] else { return entry }
        return TriggerEntry(
            entity: entry.entity, soundID: entry.soundID, eventType: entry.eventType,
            intensity: entry.intensity, cooldownSeconds: entry.cooldownSeconds, isAmbience: entry.isAmbience,
            keywords: entry.keywords.merging(words) { $0 + $1 },
            excludePatterns: entry.excludePatterns
        )
    }
}
