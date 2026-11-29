import UIKit
import Vision
import XCTest
@testable import PageChime

/// Reading in Traditional Chinese (Mandarin) and Cantonese. Every sentence
/// here is made up for the test, not from a book.
final class TraditionalChineseTests: XCTestCase {
    private func ids(_ text: String, _ language: ReadingLanguage) -> Set<String> {
        Set(StoryEventEngine().matches(in: text, language: language).map(\.soundID))
    }

    // MARK: - Languages

    func testRawValuesStayTheSameForSavedBooksAndTheServer() {
        XCTAssertEqual(ReadingLanguage.allCases.map(\.rawValue), ["en", "zh", "zh-Hant", "yue", "es", "fr", "de", "ja", "ko", "pt"])
    }

    func testEveryLanguageHasRecognitionSettingsVisionAccepts() throws {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        let supported = Set(try request.supportedRecognitionLanguages())
        for language in ReadingLanguage.allCases {
            let profile = language.profile
            XCTAssertFalse(profile.speechLocales.isEmpty, "\(language)")
            XCTAssertFalse(profile.displayName.isEmpty)
            XCTAssertFalse(profile.keywordKeys.isEmpty)
            for vision in profile.visionLanguages {
                XCTAssertTrue(supported.contains(vision), "\(language): Vision can't read \(vision)")
            }
        }
    }

    func testCantoneseIsNeverHeardByAMandarinRecognizer() {
        // zh-CN and zh-TW are Mandarin; Cantonese is zh-HK or yue-CN.
        XCTAssertFalse(ReadingLanguage.cantonese.speechLocales.contains { $0.hasPrefix("zh-CN") || $0.hasPrefix("zh-TW") || $0.hasPrefix("zh_CN") || $0.hasPrefix("zh_TW") })
        XCTAssertEqual(ReadingLanguage.cantonese.speechLocales.first, "zh-HK")
        XCTAssertEqual(ReadingLanguage.traditionalChinese.speechLocales.first, "zh-TW")
        XCTAssertNil(ReadingLanguage.cantonese.profile.speechFallbackCode)
    }

    // MARK: - Folding Traditional to Simplified

    func testFoldingKeepsEveryCharacterInPlace() {
        for text in ["森林裡有一隻貓頭鷹", "佢冇見過狗仔，喺度喊咗", "頭髮、發現、乾淨、麵包", "Mixed 文字 and 鐘聲", ""] {
            XCTAssertEqual(ChineseScript.fold(text).count, text.count, text)
        }
        XCTAssertEqual(ChineseScript.fold("貓頭鷹"), "猫头鹰")
        XCTAssertEqual(ChineseScript.fold("小猫"), "小猫", "Simplified stays as it is")
        XCTAssertEqual(ChineseScript.fold("The Wolf"), "The Wolf")
        XCTAssertEqual(ChineseScript.traditional("猫头鹰"), "貓頭鷹")
    }

    // MARK: - Keywords, Traditional (Mandarin)

    func testTraditionalTextMatchesTheChineseKeywords() {
        XCTAssertEqual(ids("森林裡有一隻貓頭鷹在叫", .traditionalChinese), ["owl_hoot", "forest_ambience"])
        XCTAssertEqual(ids("外面下雨了，還打雷", .traditionalChinese), ["rain_light", "thunder"])
        XCTAssertEqual(ids("小狗汪汪叫", .traditionalChinese), ["dog_bark"])
        XCTAssertEqual(ids("一條龍飛過天空", .traditionalChinese), ["dragon_roar"])
        XCTAssertEqual(ids("有人在敲門", .traditionalChinese), ["door_knock"])
    }

    func testTraditionalExcludePatternsStillHold() {
        XCTAssertFalse(ids("熊貓在吃竹子", .traditionalChinese).contains("cat_meow"), "A panda isn't a cat")
        XCTAssertFalse(ids("他馬上回家", .traditionalChinese).contains("horse_neigh"))
        XCTAssertFalse(ids("她帶了雨傘", .traditionalChinese).contains("rain_light"))
        XCTAssertFalse(ids("我們去看恐龍", .traditionalChinese).contains("dragon_roar"))
        XCTAssertFalse(ids("早餐喝牛奶", .traditionalChinese).contains("cow_moo"))
    }

    func testTraditionalNegationIsHeard() {
        XCTAssertTrue(ids("院子裡沒有狗", .traditionalChinese).isEmpty)
        XCTAssertTrue(ids("別怕，不是狼", .traditionalChinese).isEmpty)
    }

    func testTaiwanWords() {
        XCTAssertEqual(ids("我們坐公車去學校", .traditionalChinese), ["bus"], "公車 is a bus, not a car")
        XCTAssertEqual(ids("坐捷運回家", .traditionalChinese), ["subway"])
        XCTAssertTrue(ids("颱風來了", .traditionalChinese).contains("storm"))
        XCTAssertFalse(ids("他騎腳踏車", .traditionalChinese).contains("car"))
        XCTAssertTrue(ids("叫了一輛計程車", .traditionalChinese).contains("car"))
    }

    func testBothScriptsMatchEitherWay() {
        // A Simplified transcript (a fallback recognizer) of a Traditional reading…
        XCTAssertEqual(ids("森林里有一只猫头鹰", .traditionalChinese), ["owl_hoot", "forest_ambience"])
        // …and a Traditional book read in Simplified Chinese.
        XCTAssertEqual(ids("森林裡有一隻貓頭鷹", .chinese), ["owl_hoot", "forest_ambience"])
    }

    func testMatchPositionsAreInTheOriginalText() {
        let matches = StoryEventEngine().matches(in: "夜裡貓頭鷹叫", language: .traditionalChinese)
        XCTAssertEqual(matches.map(\.soundID), ["owl_hoot"])
        XCTAssertEqual(matches.first?.end, 5)
    }

    func testAnOwlHeardHalfWayIsNotACatInTraditionalEither() {
        let engine = StoryEventEngine()
        XCTAssertTrue(engine.matches(in: "樹上有一隻貓", language: .traditionalChinese, settled: false).isEmpty)
        XCTAssertEqual(engine.matches(in: "樹上有一隻貓", language: .traditionalChinese, settled: true).map(\.soundID), ["cat_meow"])
    }

    // MARK: - Keywords, Cantonese

    func testCantoneseWordsForTheSameAnimals() {
        XCTAssertEqual(ids("佢見到一隻狗仔", .cantonese), ["dog_bark"])
        XCTAssertEqual(ids("有隻貓仔喺度", .cantonese), ["cat_meow"])
        XCTAssertEqual(ids("一群雞仔", .cantonese), ["chicken_cluck"])
        XCTAssertEqual(ids("隻大笨象行過嚟", .cantonese), ["elephant_trumpet"])
        XCTAssertEqual(ids("樹上面有雀仔", .cantonese), ["bird_chirp"])
        XCTAssertEqual(ids("旺財大聲吠", .cantonese), ["dog_bark"])
    }

    func testCantoneseWordsThatLookLikeOtherAnimals() {
        XCTAssertEqual(ids("隻馬騮跳上樹", .cantonese), ["monkey_call"], "A monkey, not a horse")
        XCTAssertEqual(ids("草地上有隻田雞", .cantonese), ["frog_croak"], "A frog, not a chicken")
        XCTAssertEqual(ids("朝早隻雞公叫", .cantonese), ["rooster_crow"], "A rooster, not a hen")
        XCTAssertTrue(ids("佢哋喺屋企打麻雀", .cantonese).isEmpty, "Playing mahjong")
        XCTAssertTrue(ids("今朝食雞蛋", .cantonese).isEmpty, "An egg makes no sound")
    }

    func testCantoneseWeatherActionsAndVehicles() {
        XCTAssertEqual(ids("出面落雨", .cantonese), ["rain_light"])
        XCTAssertEqual(ids("突然行雷", .cantonese), ["thunder"])
        XCTAssertEqual(ids("有人拍門", .cantonese), ["door_knock"])
        XCTAssertEqual(ids("佢跳落水", .cantonese), ["water_splash"])
        XCTAssertEqual(ids("妹妹喊咗", .cantonese), ["child_crying"])
        XCTAssertEqual(ids("架白車嚟咗", .cantonese), ["ambulance_siren"], "An ambulance, not a car")
        XCTAssertTrue(ids("我哋坐的士", .cantonese).contains("car"))
        XCTAssertFalse(ids("佢踩單車", .cantonese).contains("car"))
        XCTAssertEqual(ids("坐港鐵返屋企", .cantonese), ["subway"])
    }

    func testCantoneseNegation() {
        XCTAssertTrue(ids("屋企冇狗", .cantonese).isEmpty)
        XCTAssertTrue(ids("佢唔係貓", .cantonese).isEmpty)
        XCTAssertTrue(ids("我未見過老虎", .cantonese).isEmpty)
        XCTAssertEqual(ids("我見到老虎", .cantonese), ["tiger_roar"])
    }

    func testRegionalWordsStayWithTheirLanguage() {
        XCTAssertFalse(ids("隻馬騮跳上樹", .chinese).contains("monkey_call"), "Not a Mandarin word")
        XCTAssertFalse(ids("佢唔係貓", .traditionalChinese).isEmpty, "唔 is Cantonese only")
        for entry in TriggerLibrary.keywordTriggers {
            XCTAssertEqual(entry.keywords(for: .chinese), entry.keywords["zh"] ?? [], entry.soundID)
            XCTAssertEqual(entry.keywords(for: .english), entry.keywords["en"] ?? [], entry.soundID)
        }
    }

    func testEveryRegionalSoundExists() {
        let known = Set(TriggerLibrary.keywordTriggers.map(\.soundID))
        for soundID in RegionalKeywords.table.keys {
            XCTAssertTrue(known.contains(soundID), soundID)
        }
    }

    // MARK: - Recognition hints

    func testKeywordHintsAreWrittenTraditional() {
        let traditional = TriggerLibrary.contextualStrings(for: .traditionalChinese)
        XCTAssertTrue(traditional.contains("貓頭鷹"))
        XCTAssertFalse(traditional.contains("猫头鹰"))
        XCTAssertTrue(traditional.contains("捷運"))
        let cantonese = TriggerLibrary.contextualStrings(for: .cantonese)
        XCTAssertTrue(cantonese.contains("馬騮") && cantonese.contains("行雷"))
        XCTAssertEqual(cantonese.count, Set(cantonese).count, "No duplicates")
        let simplified = TriggerLibrary.contextualStrings(for: .chinese)
        XCTAssertEqual(simplified, TriggerLibrary.keywordTriggers.flatMap { $0.keywords["zh"] ?? [] })
    }

    static let storyTraditional = [
        "阿土和咕嚕熊住在毛毛河邊。",
        "每天早上，阿土敲著小鼓，咕嚕熊唱著嘟嘟歌。",
        "有一天下大雨，阿土和咕嚕熊一路跑回毛毛河邊的家。",
    ]

    static let storyCantonese = [
        "阿土同咕嚕熊住喺毛毛河邊。",
        "每朝早，阿土打細鼓，咕嚕熊唱嘟嘟歌，佢哋好開心。",
        "有一日落大雨，阿土同咕嚕熊一路跑返毛毛河邊屋企，佢哋好攰。",
    ]

    func testTraditionalNamesAreFound() {
        let words = RecognitionHints.distinctiveWords(in: Self.storyTraditional, language: .traditionalChinese)
        XCTAssertTrue(words.contains("阿土"), "\(words)")
        XCTAssertTrue(words.contains { $0.contains("咕嚕") }, "\(words)")
        XCTAssertTrue(words.contains { $0.contains("毛毛河") }, "\(words)")
    }

    func testCantoneseNamesAreFoundButNotEverydayCantonese() {
        let words = RecognitionHints.distinctiveWords(in: Self.storyCantonese, language: .cantonese)
        XCTAssertTrue(words.contains("阿土"), "\(words)")
        XCTAssertTrue(words.contains { $0.contains("咕嚕") }, "\(words)")
        XCTAssertFalse(words.contains("佢哋"), "\(words)")
        XCTAssertFalse(words.contains { $0.hasPrefix("佢") }, "\(words)")
    }

    func testTraditionalHintsAreNamesAndCuesButNotThePagesPhrases() {
        var open = BookPage(number: 1, text: Self.storyCantonese[1], status: .ready)
        open.cues = [BookPage.Cue(soundID: "drum", trigger: "阿土打細鼓", isAmbience: false, type: .object)]
        let distinctive = RecognitionHints.distinctiveWords(in: Self.storyCantonese, language: .cantonese)
        let hints = RecognitionHints.hints(open: open, next: nil, distinctive: distinctive, language: .cantonese)
        XCTAssertTrue(hints.contains("阿土"), "\(hints)")
        XCTAssertTrue(hints.contains("阿土打細鼓"))
        XCTAssertFalse(hints.contains("每朝早"), "\(hints)")
        XCTAssertTrue(hints.contains("貓咪"), "Then the keywords, written Traditional")
        XCTAssertLessThanOrEqual(hints.count, RecognitionHints.limit)
    }

    // MARK: - Page cues, phrase cache and shared plans

    func testCuePhrasesCompareAcrossScripts() {
        XCTAssertEqual(
            SoundCache.normalize("貓頭鷹，咕咕叫！", language: .traditionalChinese),
            SoundCache.normalize("猫头鹰咕咕叫", language: .traditionalChinese)
        )
        XCTAssertEqual(SoundCache.normalize("The Owl", language: .english), "theowl")
    }

    func testSharedPlanHashesUseTheCharactersAsPrinted() {
        // The same vector is checked in backend/test/shared.test.mjs.
        XCTAssertEqual(PlanHash.fnv1a("小 貓 叫"), 0x40AC_BD23)
        XCTAssertEqual(PlanHash.tokens("小貓，喵喵叫。", .traditionalChinese), ["小", "貓", "喵", "喵", "叫"])
        XCTAssertEqual(PlanHash.tokens("佢哋好開心", .cantonese).count, 5)
        XCTAssertEqual(PlanHash.gramSize(.cantonese), 3)
    }

    // MARK: - Page text

    private func page(_ lines: [String]) -> UIImage {
        let size = CGSize(width: 1200, height: 900)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 54, weight: .regular),
                .foregroundColor: UIColor.black,
            ]
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: 80, y: 100 + CGFloat(index) * 110), withAttributes: attributes)
            }
        }
    }

    func testReadsTraditionalCharacters() async throws {
        let text = try await VisionTextRecognizer().recognizeText(in: page(["大野狼來敲門", "小豬說不開不開"]), language: .traditionalChinese)
        XCTAssertTrue(text.contains("敲門"), text)
        XCTAssertTrue(text.contains("說"), text)
    }

    func testReadsCantoneseCharacters() async throws {
        let text = try await VisionTextRecognizer().recognizeText(in: page(["佢見到一隻馬騮", "喺樹上面跳嚟跳去"]), language: .cantonese)
        XCTAssertTrue(text.contains("馬騮"), text)
        XCTAssertTrue(text.contains("喺"), text)
    }
}
