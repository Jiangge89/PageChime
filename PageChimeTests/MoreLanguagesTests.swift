import XCTest
@testable import PageChime

/// Spanish, French, German, Japanese, Korean and Portuguese
/// (book-centered-design 8.2, step 2). Every sentence here is made up for
/// the test, not from a book.
final class MoreLanguagesTests: XCTestCase {
    private let newLanguages: [ReadingLanguage] = [.spanish, .french, .german, .japanese, .korean, .portuguese]

    private func ids(_ text: String, _ language: ReadingLanguage) -> Set<String> {
        Set(StoryEventEngine().matches(in: text, language: language).map(\.soundID))
    }

    // MARK: - Languages

    func testNewLanguagesComeAfterChineseInTheDesignsOrder() {
        XCTAssertEqual(Array(ReadingLanguage.allCases.suffix(6)), newLanguages)
        for language in newLanguages {
            XCTAssertFalse(language.profile.hasKeywordLibrary, "\(language)")
            XCTAssertEqual(language.profile.keywordKeys, [language.rawValue])
        }
        for language in [ReadingLanguage.english, .chinese, .traditionalChinese, .cantonese] {
            XCTAssertTrue(language.profile.hasKeywordLibrary, "\(language)")
        }
        XCTAssertTrue(ReadingLanguage.japanese.isCharacterBased)
        XCTAssertFalse(ReadingLanguage.japanese.isChinese)
        XCTAssertFalse(ReadingLanguage.korean.isCharacterBased)
    }

    func testSpeechPrefersThePhonesRegion() {
        XCTAssertEqual(ReadingLanguage.spanish.preferredSpeechLocales(region: "MX").first, "es-MX")
        XCTAssertEqual(ReadingLanguage.spanish.preferredSpeechLocales(region: "ES").first, "es-ES")
        XCTAssertEqual(ReadingLanguage.spanish.preferredSpeechLocales(region: "DE").first, "es-ES")
        XCTAssertEqual(ReadingLanguage.french.preferredSpeechLocales(region: "CA").first, "fr-CA")
        XCTAssertEqual(ReadingLanguage.portuguese.preferredSpeechLocales(region: "PT").first, "pt-PT")
        XCTAssertEqual(ReadingLanguage.portuguese.preferredSpeechLocales(region: "BR").first, "pt-BR")
        XCTAssertEqual(Set(ReadingLanguage.spanish.preferredSpeechLocales(region: "MX")), Set(ReadingLanguage.spanish.speechLocales))
        // Languages that were there before keep their order.
        XCTAssertEqual(ReadingLanguage.english.preferredSpeechLocales(region: "GB"), ReadingLanguage.english.speechLocales)
        XCTAssertEqual(ReadingLanguage.chinese.preferredSpeechLocales(region: "TW"), ReadingLanguage.chinese.speechLocales)
    }

    func testBooksWithoutWordsAreNamedInTheirLanguage() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(StoredBook.title(from: [], language: .spanish, date: date).hasPrefix("Fotografiado el "))
        XCTAssertTrue(StoredBook.title(from: [], language: .german, date: date).hasPrefix("Fotografiert am "))
        XCTAssertTrue(StoredBook.title(from: [], language: .japanese, date: date).hasPrefix("撮影 "))
        XCTAssertTrue(StoredBook.title(from: [], language: .chinese, date: date).hasPrefix("拍于 "))
        XCTAssertTrue(StoredBook.title(from: [], language: .cantonese, date: date).hasPrefix("拍於 "))
        XCTAssertTrue(StoredBook.title(from: [], language: .english, date: date).hasPrefix("Photographed "))
    }

    // MARK: - Folding

    func testAccentsAreDroppedOneCharacterForOne() {
        XCTAssertEqual(Accents.strip("El lobo aulló, después llovió"), "El lobo aullo, despues llovio")
        XCTAssertEqual(Accents.strip("Forêt, garçon, Bär, coração"), "Foret, garcon, Bar, coracao")
        // Decomposed input (e + combining acute) folds the same.
        XCTAssertEqual(Accents.strip("cafe\u{301}"), "cafe")
        for text in ["aulló", "e\u{301}té", "\u{301}stray", "ß and ø stay", "犬がほえた", "강아지", ""] {
            XCTAssertEqual(Accents.strip(text).count, text.count, text)
        }
        XCTAssertEqual(Accents.strip("ß and ø stay"), "ß and ø stay")
        // Japanese voiced kana aren't accents and Japanese doesn't fold them.
        XCTAssertEqual(ReadingLanguage.japanese.folded("がっこう"), "がっこう")
        XCTAssertEqual(ReadingLanguage.japanese.folded("ＡＢＣのｶﾞｯｺｳ"), "ABCのガッコウ")
        XCTAssertEqual(ReadingLanguage.english.folded("Café"), "Café")
    }

    // MARK: - Hashes, the same as the server

    /// The same vectors as backend/test/shared.test.mjs.
    func testTokensAndHashesMatchTheServer() {
        XCTAssertEqual(PlanHash.tokens("¡El lobo aulló bajo la luna! Después, llamaron.", .spanish),
                       ["el", "lobo", "aullo", "bajo", "la", "luna", "despues", "llamaron"])
        XCTAssertEqual(PlanHash.tokens("Le loup a hurlé ; puis l’oiseau chanta près de la forêt.", .french),
                       ["le", "loup", "a", "hurle", "puis", "loiseau", "chanta", "pres", "de", "la", "foret"])
        XCTAssertEqual(PlanHash.tokens("Der Bär brummte. Draußen läuteten die Glocken!", .german),
                       ["der", "bar", "brummte", "draußen", "lauteten", "die", "glocken"])
        XCTAssertEqual(PlanHash.tokens("O cão latiu; a galinha cacarejou no quintal.", .portuguese),
                       ["o", "cao", "latiu", "a", "galinha", "cacarejou", "no", "quintal"])
        XCTAssertEqual(PlanHash.tokens("犬がワンワン、ＡＢＣのｶﾞｯｺｳ。", .japanese),
                       ["犬", "が", "ワ", "ン", "ワ", "ン", "a", "b", "c", "の", "ガ", "ッ", "コ", "ウ"])
        XCTAssertEqual(PlanHash.tokens("강아지가 멍멍 짖었어요. 고양이는 야옹!", .korean),
                       ["강아지가", "멍멍", "짖었어요", "고양이는", "야옹"])
        XCTAssertEqual(PlanHash.tokens("Café", .english), ["café"])
        XCTAssertEqual(PlanHash.fnv1a("lobo aullo"), 0xC29D_4A64)
        XCTAssertEqual(PlanHash.fnv1a("犬 が ワ"), 0x0613_75FF)
        XCTAssertEqual(PlanHash.fnv1a("강아지가 멍멍"), 0x0A95_A9DA)
        XCTAssertEqual(PlanHash.fingerprint("犬がほえた", .japanese).count, 3)
        XCTAssertEqual(PlanHash.fingerprint("강아지가 멍멍 짖었어요", .korean).count, 2)
        // Chinese hashes are as they were.
        XCTAssertEqual(PlanHash.tokens("小貓，喵喵叫。", .traditionalChinese), ["小", "貓", "喵", "喵", "叫"])
    }

    func testAPageMatchesWhetherOrNotThePhotoKeptItsAccents() {
        let printed = PlanHash.fingerprint("El lobo aulló bajo la luna. Después llamaron a la puerta, toc toc.", .spanish)
        let photographed = PlanHash.fingerprint("El lobo aullo bajo la luna. Despues llamaron a la puerta, toc toc", .spanish)
        XCTAssertEqual(PlanHash.similarity(printed, photographed), 1)
    }

    func testSharedCuesAreFoundAgainInEachScript() {
        func page(_ cues: [SharedBookPlan.Cue]) -> SharedBookPlan.Page {
            SharedBookPlan.Page(position: 1, fingerprint: [], hasText: true, cues: cues, ambience: nil, elements: [],
                                arrival: nil, upcoming: [], matches: 1)
        }
        let spanish = SharedBookPlan.cues(
            of: page([.init(id: "wolf_howl", hash: PlanHash.fnv1a("el lobo aullo"), len: 3, pos: 0.6)]),
            in: "Por la noche el lobo aulló.", language: .spanish
        )
        XCTAssertEqual(spanish.map(\.id), ["wolf_howl"])
        let japanese = SharedBookPlan.cues(
            of: page([.init(id: "dog_bark", hash: PlanHash.fnv1a("ワ ン ワ ン"), len: 4, pos: 0.4)]),
            in: "犬がワンワン。", language: .japanese
        )
        XCTAssertEqual(japanese.map(\.trigger), ["ワンワン"])
        let korean = SharedBookPlan.cues(
            of: page([.init(id: "dog_bark", hash: PlanHash.fnv1a("강아지가 멍멍"), len: 2, pos: 0)]),
            in: "강아지가 멍멍 짖었어요.", language: .korean
        )
        XCTAssertEqual(korean.map(\.trigger), ["강아지가 멍멍"])
    }

    /// A photographed page's cue is heard when the reader says it, accents or not.
    func testCuePhrasesCompareWithoutAccentsOrWidths() {
        XCTAssertEqual(SoundCache.normalize("El lobo AULLÓ", language: .spanish), SoundCache.normalize("el lobo aullo", language: .spanish))
        XCTAssertEqual(SoundCache.normalize("Ｄｏｇ が ほえた", language: .japanese), "dogがほえた")
        XCTAssertEqual(SoundCache.normalize("강아지가 멍멍!", language: .korean), "강아지가멍멍")
        // English is compared as before.
        XCTAssertEqual(SoundCache.normalize("Café", language: .english), "café")
    }

    // MARK: - The few starter words

    func testEveryDemoSentencePlaysItsThreeSounds() {
        for language in newLanguages {
            let demo = DemoSentence.for(language)
            let text = demo.pieces.map(\.text).joined()
            XCTAssertEqual(ids(text, language), ["dog_bark", "thunder", "rain_light"], "\(language): \(text)")
            for piece in demo.pieces {
                guard let soundID = piece.soundID else { continue }
                XCTAssertTrue(ids(piece.text, language).contains(soundID), "\(language): \(piece.text)")
            }
            // As speech recognition hears it: no punctuation, any case.
            let spoken = text.filter { !$0.isPunctuation }.lowercased()
            XCTAssertEqual(ids(spoken, language), ["dog_bark", "thunder", "rain_light"], "\(language): \(spoken)")
        }
    }

    func testStarterWordsWithAndWithoutAccents() {
        XCTAssertEqual(ids("el perro ladro", .spanish), ["dog_bark"])
        XCTAssertEqual(ids("Los perros", .spanish), ["dog_bark"])
        XCTAssertEqual(ids("o cao latiu", .portuguese), ["dog_bark"])
        XCTAssertEqual(ids("um trovao", .portuguese), ["thunder"])
        XCTAssertEqual(ids("Il pleut", .french), ["rain_light"])
        // Japanese as speech writes it, in kanji or kana.
        XCTAssertEqual(ids("いぬがわんわん", .japanese), ["dog_bark"])
        XCTAssertEqual(ids("かみなりがなった", .japanese), ["thunder"])
    }

    func testStarterWordsDontFireInsideOtherWords() {
        XCTAssertTrue(ids("Die Hundehütte war leer.", .german).isEmpty)
        XCTAssertTrue(ids("Regenbogen", .german).isEmpty)
        XCTAssertTrue(ids("le chienlit", .french).isEmpty)
        // Korean: 개구리 is a frog, 비행기 a plane.
        XCTAssertTrue(ids("개구리가 개굴개굴 울었어요", .korean).isEmpty)
        XCTAssertTrue(ids("비행기가 날아갔어요", .korean).isEmpty)
        // Korean particles after the word are fine.
        XCTAssertEqual(ids("강아지는 잠을 잤어요", .korean), ["dog_bark"])
    }

    func testNegatedStarterWordsDontPlay() {
        XCTAssertTrue(ids("No había ningún perro en la casa.", .spanish).isEmpty)
        XCTAssertTrue(ids("Il n'y avait pas de chien.", .french).isEmpty)
        XCTAssertTrue(ids("Da war kein Hund.", .german).isEmpty)
        XCTAssertTrue(ids("Não havia nenhum cachorro.", .portuguese).isEmpty)
    }

    func testNoOtherKeywordsInTheNewLanguages() {
        // Everything else waits for photographed books and AI (8.3).
        let withWords = TriggerLibrary.keywordTriggers.filter { !$0.keywords(for: .spanish).isEmpty }.map(\.soundID)
        XCTAssertEqual(Set(withWords), ["dog_bark", "thunder", "rain_light"])
        XCTAssertTrue(ids("El gato maulló y la vaca mugió.", .spanish).isEmpty)
        XCTAssertTrue(ids("猫がニャーとないた", .japanese).isEmpty)
        // English words aren't heard in Spanish, nor Spanish ones in English.
        XCTAssertTrue(ids("the dog barked", .spanish).isEmpty)
        XCTAssertTrue(ids("el perro ladró", .english).isEmpty)
    }

    // MARK: - Recognition hints

    func testRecognitionHintsWorkInEachLanguage() {
        let pages = ["Pimpolín el zorro corrió.", "Pimpolín saltó el río."]
        XCTAssertTrue(RecognitionHints.distinctiveWords(in: pages, language: .spanish).contains("Pimpolín"))
        for language in newLanguages {
            // Doesn't crash and gives phrases in the language's own text.
            _ = RecognitionHints.phrases(in: "犬がワンワンほえた。강아지가 멍멍. El perro ladró.", language: language)
            XCTAssertNotNil(TriggerLibrary.contextualStrings(for: language))
        }
    }
}
