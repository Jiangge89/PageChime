import Speech
import XCTest
@testable import PageChime

/// The words speech recognition is told to listen for while a book is read.
final class RecognitionHintsTests: XCTestCase {
    /// An original story with made-up names, as picture books have.
    static let story = [
        "Zibbo the glimmerwump lived under the Pellory bridge with her friend Ottoline.",
        "Every morning Zibbo hummed a snorfle song, and Ottoline tapped the drum.",
        "One rainy day a quoggle splashed out of the river. Zibbo and Ottoline ran all the way home to Pellory.",
    ]
    static let madeUp = ["Zibbo", "glimmerwump", "Pellory", "Ottoline", "snorfle", "quoggle"]
    static let storyChinese = [
        "阿土和咕噜熊住在毛毛河边。",
        "每天早上，阿土敲着小鼓，咕噜熊唱着嘟嘟歌。",
        "有一天下大雨，一只呱呱龙从河里跳出来。阿土和咕噜熊一路跑回了毛毛河边的家。",
    ]
    static let madeUpChinese = ["阿土", "咕噜熊", "毛毛河", "嘟嘟歌", "呱呱龙"]

    func testNamesAndMadeUpWordsOfTheWholeBookAreFound() {
        let words = RecognitionHints.distinctiveWords(in: Self.story, language: .english)
        for word in Self.madeUp {
            XCTAssertTrue(words.contains(word), "\(word) in \(words)")
        }
        for everyday in ["the", "lived", "morning", "river", "drum", "home"] {
            XCTAssertFalse(words.contains(everyday), "\(everyday) needs no hint: \(words)")
        }
        XCTAssertEqual(words.first, "Zibbo", "The most frequent first")
    }

    func testChineseNamesAreWordsThatRecurThroughTheBook() {
        let words = RecognitionHints.distinctiveWords(in: ["阿土推开门，外面下着大雨。", "阿土跑进了咕噜森林。", "咕噜森林里很安静，我们都睡了。"], language: .chinese)
        XCTAssertTrue(words.contains("阿土"), "\(words)")
        XCTAssertTrue(words.contains { $0.contains("咕噜") }, "\(words)")
        XCTAssertFalse(words.contains("我们"))
    }

    func testPagesAreCutIntoShortPhrasesThatDontEndOnLittleWords() {
        XCTAssertEqual(
            RecognitionHints.phrases(in: "Zibbo the glimmerwump lived under the Pellory bridge with her friend Ottoline.", language: .english),
            ["Zibbo the glimmerwump lived", "under the Pellory bridge", "with her friend Ottoline"]
        )
        XCTAssertEqual(
            RecognitionHints.phrases(in: "Every morning Zibbo hummed a snorfle song, and Ottoline tapped the drum.", language: .english),
            ["Every morning Zibbo hummed", "a snorfle song", "and Ottoline tapped the drum"]
        )
        for phrase in RecognitionHints.phrases(in: Self.story.joined(separator: " "), language: .english) {
            let last = String(phrase.split(separator: " ").last ?? "").lowercased()
            XCTAssertFalse(RecognitionHints.littleWords.contains(last), phrase)
        }
        XCTAssertEqual(RecognitionHints.phrases(in: "阿土推开门，外面下着大雨。", language: .chinese), ["阿土推开门", "外面下着大雨"])
        XCTAssertEqual(RecognitionHints.phrases(in: "咕噜熊每天早上都唱着嘟嘟歌", language: .chinese), ["咕噜熊每天早上", "都唱着嘟嘟歌"])
    }

    func testNamesComeFirstThenThisPageThenTheNextThenKeywords() {
        var open = BookPage(number: 1, text: Self.story[0], status: .ready)
        open.cues = [BookPage.Cue(soundID: "bridge_creak", trigger: "under the Pellory bridge", isAmbience: false, type: .object)]
        let next = BookPage(number: 2, text: Self.story[1], status: .ready)
        let distinctive = RecognitionHints.distinctiveWords(in: Self.story, language: .english)
        let hints = RecognitionHints.hints(open: open, next: next, distinctive: distinctive, language: .english)

        XCTAssertLessThanOrEqual(hints.count, RecognitionHints.limit)
        XCTAssertEqual(Array(hints.prefix(distinctive.count)), distinctive)
        let trigger = try? XCTUnwrap(hints.firstIndex(of: "under the Pellory bridge"))
        let nextPhrase = try? XCTUnwrap(hints.firstIndex(of: "Every morning Zibbo hummed"))
        let keyword = try? XCTUnwrap(hints.firstIndex(of: "dog"))
        XCTAssertLessThan(trigger ?? .max, nextPhrase ?? .max)
        XCTAssertLessThan(nextPhrase ?? .max, keyword ?? .max)
        XCTAssertEqual(Set(hints.map { $0.lowercased() }).count, hints.count, "No repeats")
    }

    func testChineseHintsAreNamesAndCuesButNotThePagesPhrases() {
        var open = BookPage(number: 1, text: Self.storyChinese[0], status: .ready)
        open.cues = [BookPage.Cue(soundID: "drum", trigger: "敲着小鼓", isAmbience: false, type: .object)]
        let distinctive = RecognitionHints.distinctiveWords(in: Self.storyChinese, language: .chinese)
        let hints = RecognitionHints.hints(open: open, next: nil, distinctive: distinctive, language: .chinese)
        XCTAssertTrue(hints.contains("阿土") && hints.contains("咕噜熊"), "\(hints)")
        XCTAssertTrue(hints.contains("敲着小鼓"))
        XCTAssertFalse(hints.contains("阿土和咕噜熊住"), "\(hints)")
    }

    // MARK: - Measured with real speech recognition

    /// Before and after: the same recording (macOS `say` reading `story`)
    /// through Apple's speech recognition, without hints and with the
    /// book's. Needs PAGECHIME_HINTS_AUDIO (a folder with hints-en.wav) and
    /// speech recognition allowed in the simulator:
    ///
    ///   say -o hints-en.aiff "<story>" && afconvert -f WAVE -d LEI16@16000 hints-en.aiff hints-en.wav
    func testHintsHelpRecognitionHearTheBooksNames() async throws {
        try await measure(Self.story, madeUp: Self.madeUp, language: .english, locale: "en-US", file: "hints-en.wav")
    }

    /// The same in Chinese (hints-zh.wav: `say -v Tingting` reading `storyChinese`).
    func testHintsHelpRecognitionHearTheBooksNamesInChinese() async throws {
        try await measure(Self.storyChinese, madeUp: Self.madeUpChinese, language: .chinese, locale: "zh-CN", file: "hints-zh.wav")
    }

    private func measure(_ story: [String], madeUp: [String], language: ReadingLanguage, locale: String, file: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["PAGECHIME_HINTS_AUDIO"] else {
            throw XCTSkip("Set PAGECHIME_HINTS_AUDIO to a folder with \(file)")
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw XCTSkip("Speech recognition isn't allowed for the app in this simulator")
        }
        let url = URL(fileURLWithPath: folder).appendingPathComponent(file)
        guard FileManager.default.fileExists(atPath: url.path) else { throw XCTSkip("No \(file)") }
        let pages = story.enumerated().map { BookPage(number: $0.offset + 1, text: $0.element, status: .ready) }
        let distinctive = RecognitionHints.distinctiveWords(in: story, language: language)
        let hints = RecognitionHints.hints(open: pages[0], next: pages[1], distinctive: distinctive, language: language)
        // Before: the keywords (the open pages' cue phrases were added too; this story has none).
        let oldHints = TriggerLibrary.contextualStrings(for: language)
        let recognizer = try XCTUnwrap(SFSpeechRecognizer(locale: Locale(identifier: locale)))
        let onDevice = recognizer.supportsOnDeviceRecognition

        func heard(_ contextualStrings: [String]) async throws -> (text: String, names: Int) {
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.contextualStrings = Array(contextualStrings.prefix(RecognitionHints.limit))
            request.requiresOnDeviceRecognition = onDevice
            request.shouldReportPartialResults = false
            let text: String = try await withCheckedThrowingContinuation { continuation in
                var done = false
                recognizer.recognitionTask(with: request) { result, error in
                    guard !done else { return }
                    if let result, result.isFinal {
                        done = true
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    } else if let error {
                        done = true
                        continuation.resume(throwing: error)
                    }
                }
            }
            let lower = text.lowercased()
            return (text, madeUp.filter { lower.contains($0.lowercased()) }.count)
        }
        print("Recognition \(onDevice ? "on device" : "on Apple's servers"), \(language.rawValue); hints: \(hints.prefix(12))")
        var results: [String: (text: String, names: Int)] = [:]
        for (name, strings) in [("before: keywords", oldHints), ("names only", distinctive), ("after: names, pages, keywords", hints)] {
            let result = try await heard(strings)
            results[name] = result
            print("[\(name)] \(result.names)/\(madeUp.count) made-up words, \(result.text.count) characters: \(result.text)")
        }
        let before = try XCTUnwrap(results["before: keywords"]), after = try XCTUnwrap(results["after: names, pages, keywords"])
        XCTAssertGreaterThanOrEqual(after.names, before.names)
        XCTAssertGreaterThan(Double(after.text.count), Double(before.text.count) * 0.85, "Hints mustn't cut recognition short")
    }
}
