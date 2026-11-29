import Foundation

/// Keywords that only some Chinese readers say, added to the shared Chinese
/// ("zh") keywords of `TriggerLibrary`.
///
/// The shared keywords are written Simplified and need no Traditional copy:
/// Chinese text is folded to Simplified before it's matched (`ChineseScript`),
/// so 貓頭鷹 is 猫头鹰. What's here are other words, written as the reader's
/// books and speech recognition write them:
/// - "zh-Hant": Taiwan Mandarin words (公車 is a bus there, not a car).
/// - "yue": Cantonese words and onomatopoeia (馬騮 is a monkey, not a horse;
///   田雞 is a frog, not a chicken; 落雨, 行雷, 狗仔 and 雞仔 already match
///   through 雨, 雷, 狗 and 鸡).
enum RegionalKeywords {
    struct Words {
        var keywords: [String: [String]] = [:]
        var excludes: [String: [String]] = [:]
    }

    /// By sound id.
    static let table: [String: Words] = [
        // Animals
        "frog_croak": Words(keywords: ["yue": ["田雞"], "zh-Hant": ["田雞"]]),
        // 吠 is barking, said of dogs (狗吠, 大聲吠).
        "dog_bark": Words(keywords: ["yue": ["吠"]]),
        "chicken_cluck": Words(excludes: [
            "yue": ["田雞", "雞公", "雞蛋", "雞肉", "雞翼", "雞髀"],
            "zh-Hant": ["田雞", "雞蛋", "雞肉"],
        ]),
        "rooster_crow": Words(keywords: ["yue": ["雞公"]]),
        "monkey_call": Words(keywords: ["yue": ["馬騮"]]),
        "horse_neigh": Words(excludes: ["yue": ["馬騮"]]),
        "elephant_trumpet": Words(keywords: ["yue": ["大笨象"]]),
        // 打麻雀 is playing mahjong.
        "bird_chirp": Words(keywords: ["yue": ["雀仔", "白鴿"]], excludes: ["yue": ["打麻雀", "麻雀館"]]),
        "snoring": Words(keywords: ["yue": ["扯鼻鼾", "鼻鼾"]]),
        "mouse_squeak": Words(keywords: ["yue": ["老鼠仔"]]),
        // Weather
        "thunder": Words(keywords: ["yue": ["行雷", "雷公"]]),
        "storm": Words(keywords: ["yue": ["打風", "颱風", "風暴"], "zh-Hant": ["颱風", "風暴"]]),
        "rain_light": Words(excludes: ["yue": ["雨褸"]]),
        // Actions
        "door_knock": Words(keywords: ["yue": ["拍門"]]),
        "door_slam": Words(keywords: ["yue": ["閂門"]]),
        "footsteps": Words(keywords: ["yue": ["行路"]]),
        "water_splash": Words(keywords: ["yue": ["跳落水", "跌落水"]]),
        // 喊 is crying in Cantonese, but shouting in written Chinese.
        "child_crying": Words(keywords: ["yue": ["喊咗", "喊到", "眼淚"], "zh-Hant": ["眼淚"]]),
        // Vehicles
        "car": Words(
            keywords: ["yue": ["的士", "私家車"], "zh-Hant": ["計程車"]],
            excludes: [
                "yue": ["單車", "白車", "電車"],
                "zh-Hant": ["單車", "腳踏車", "自行車", "機車", "公車", "遊覽車"],
            ]
        ),
        "bus": Words(keywords: ["yue": ["小巴", "雙層巴士"], "zh-Hant": ["公車", "遊覽車"]]),
        "subway": Words(keywords: ["yue": ["港鐵"], "zh-Hant": ["捷運"]]),
        "ambulance_siren": Words(keywords: ["yue": ["白車"]]),
        "police_siren": Words(keywords: ["yue": ["差人"]]),
        // Places
        "ocean_waves": Words(keywords: ["yue": ["海灘", "沙灘"], "zh-Hant": ["海灘", "沙灘"]]),
        "night_ambience": Words(keywords: ["yue": ["晚黑"]]),
    ]

    static func adding(to entry: TriggerEntry) -> TriggerEntry {
        guard let words = table[entry.soundID] else { return entry }
        return TriggerEntry(
            entity: entry.entity, soundID: entry.soundID, eventType: entry.eventType,
            intensity: entry.intensity, cooldownSeconds: entry.cooldownSeconds, isAmbience: entry.isAmbience,
            keywords: entry.keywords.merging(words.keywords) { $0 + $1 },
            excludePatterns: entry.excludePatterns.merging(words.excludes) { $0 + $1 }
        )
    }
}
