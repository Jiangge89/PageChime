import AVFoundation
import Speech
import XCTest
@testable import PageChime

/// A whole story read aloud without scanning, at a parent's reading pace,
/// through the live pipeline (keyword path, scene LLM, cloud library).
/// Only the microphone (a paced reader) and the speaker (a recorder) are
/// stand-ins. Prints a line-by-line report of what played, how late, and
/// why, then checks the parts that must always work:
///
///   TEST_RUNNER_PAGECHIME_LIVE_BACKEND=http://localhost:8787 xcodebuild test \
///     -only-testing:PageChimeTests/StoryRunTests ...
@MainActor
final class StoryRunTests: XCTestCase {
    private var backend: Backend!
    private var root: URL!
    private var library: SoundLibrary!

    override func setUp() async throws {
        guard let value = ProcessInfo.processInfo.environment["PAGECHIME_LIVE_BACKEND"],
              let url = URL(string: value)
        else { throw XCTSkip("Set PAGECHIME_LIVE_BACKEND to run story runs") }
        backend = Backend(baseURL: url)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Story-\(UUID().uuidString)")
        library = SoundLibrary(
            backend: backend,
            directory: root.appendingPathComponent("support"),
            cacheDirectory: root.appendingPathComponent("cache")
        )
        await library.refresh()
        XCTAssertGreaterThan(library.version, 0, "Library manifest should load")
    }

    override func tearDown() {
        if let root { try? FileManager.default.removeItem(at: root) }
        super.tearDown()
    }

    func testEnglishStory() async throws {
        try await run(StoryScript.english, language: .english, tokensPerSecond: 2.6)
    }

    func testChineseStory() async throws {
        // Two characters per token: about four characters a second.
        try await run(StoryScript.chinese, language: .chinese, tokensPerSecond: 2)
    }

    /// The Chinese story in Traditional characters, read in Mandarin.
    func testTraditionalChineseStory() async throws {
        try await run(StoryScript.traditional, language: .traditionalChinese, tokensPerSecond: 2)
    }

    /// The same story told in Cantonese (its own wording, not a conversion).
    func testCantoneseStory() async throws {
        try await run(StoryScript.cantonese, language: .cantonese, tokensPerSecond: 2)
    }

    /// Languages without a keyword list (book-centered-design 8.3): only
    /// the demo's starter words play at once; everything else is up to AI.
    func testSpanishStory() async throws {
        try await run(StoryScript.spanish, language: .spanish, tokensPerSecond: 2.6)
    }

    func testJapaneseStory() async throws {
        try await run(StoryScript.japanese, language: .japanese, tokensPerSecond: 2)
    }

    // MARK: - Real speech recognition

    /// The same stories spoken (macOS `say`) and fed to Apple's speech
    /// recognition at real-time speed, as from the microphone. Shows what
    /// recognition makes of each word and how long it takes, apart from
    /// the app's own time. Needs PAGECHIME_STORY_AUDIO (a folder with
    /// en.wav and zh.wav) and speech recognition allowed in the simulator.
    func testEnglishStoryThroughSpeechRecognition() async throws {
        try await runRecorded(StoryScript.english, language: .english, file: "en.wav")
    }

    func testChineseStoryThroughSpeechRecognition() async throws {
        try await runRecorded(StoryScript.chinese, language: .chinese, file: "zh.wav")
    }

    private func runRecorded(_ story: [StoryScript.Page], language: ReadingLanguage, file: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["PAGECHIME_STORY_AUDIO"] else {
            throw XCTSkip("Set PAGECHIME_STORY_AUDIO to a folder with en.wav and zh.wav")
        }
        guard SFSpeechRecognizer.authorizationStatus() == .authorized else {
            throw XCTSkip("Speech recognition isn't allowed for the app in this simulator")
        }
        let speech = try RecordedSpeech(url: URL(fileURLWithPath: folder).appendingPathComponent(file), language: language)
        let player = TimedPlayer()
        let matcher = BackendSoundMatcher(backend: backend)
        let viewModel = ReadingSessionViewModel(
            speechService: speech,
            soundPlayer: player,
            llmService: matcher,
            soundCache: SoundCache(fileURL: root.appendingPathComponent("cache.json")),
            catalog: library,
            prefetcher: library,
            pageAnalyzer: matcher,
            textRecognizer: VisionTextRecognizer(),
            bookStore: nil
        )
        viewModel.changeLanguage(language)
        viewModel.beginStory()
        viewModel.startReading()
        let deadline = Date().addingTimeInterval(240)
        while !speech.isFinished, Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        try await Task.sleep(nanoseconds: 5_000_000_000)
        viewModel.endStory()

        print(RecordedReport(story: story, speech: speech, player: player, logs: viewModel.analysisLogs).text)
        XCTAssertTrue(speech.isFinished, "Recognition didn't finish")
    }

    // MARK: - Running a story

    private func run(_ story: [StoryScript.Page], language: ReadingLanguage, tokensPerSecond: Double) async throws {
        let reader = PacedReader(story: story, language: language, tokensPerSecond: tokensPerSecond)
        let player = TimedPlayer()
        let matcher = BackendSoundMatcher(backend: backend)
        let viewModel = ReadingSessionViewModel(
            speechService: reader,
            soundPlayer: player,
            llmService: matcher,
            soundCache: SoundCache(fileURL: root.appendingPathComponent("cache.json")),
            catalog: library,
            prefetcher: library,
            pageAnalyzer: matcher,
            textRecognizer: VisionTextRecognizer(),
            bookStore: nil
        )
        viewModel.changeLanguage(language)
        player.downloaded = { [library = library!] id in library.localFile(for: id) != nil || AudioBufferCache.bundledFile(for: id) != nil }

        viewModel.beginStory()
        viewModel.startReading()
        let deadline = Date().addingTimeInterval(240)
        while !reader.isFinished, Date() < deadline {
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        // Let the last segment's analysis come back.
        try await Task.sleep(nanoseconds: 5_000_000_000)
        viewModel.endStory()

        let report = StoryReport(story: story, reader: reader, player: player, logs: viewModel.analysisLogs)
        print(report.text(title: "\(language.displayName) story"))

        XCTAssertTrue(reader.isFinished, "The reader didn't finish in time")
        for miss in report.requiredMisses {
            XCTFail("Missed a keyword sound: \(miss)")
        }
        for late in report.lateKeywordHits {
            XCTFail("Keyword sound was late: \(late)")
        }
        for repeat_ in report.repeats {
            XCTFail("Played again for one mention: \(repeat_)")
        }
    }
}

// MARK: - The story

/// An original story with a farm, a forest, a storm and a night indoors,
/// and the sounds a listener would expect at each line.
enum StoryScript {
    struct Cue {
        /// Words in the line at whose end the sound should start.
        let word: String
        /// Sounds that count as right.
        let ids: Set<String>
        /// Keyword sounds must play at once; the rest are up to the LLM.
        let keyword: Bool
    }

    struct Line {
        let text: String
        let cues: [Cue]
    }

    struct Page {
        let lines: [Line]
        /// Ambience that fits the end of the page (any of them).
        let scene: Set<String>
    }

    static func kw(_ word: String, _ ids: String...) -> Cue { Cue(word: word, ids: Set(ids), keyword: true) }
    static func llm(_ word: String, _ ids: String...) -> Cue { Cue(word: word, ids: Set(ids), keyword: false) }

    static let wolf: [String] = ["wolf_howl", "wolf_growl"]

    static let english: [Page] = [
        Page(lines: [
            Line(text: "Early one morning on the farm, the rooster crowed.", cues: [kw("rooster", "rooster_crow")]),
            Line(text: "Pip the little pig woke up and oinked.", cues: [llm("pig", "pig_oink")]),
            Line(text: "The cows mooed and the sheep went baa.", cues: [kw("cows", "cow_moo"), kw("sheep", "sheep_baa")]),
            Line(text: "His best friend, a puppy called Max, barked hello.", cues: [kw("puppy", "dog_bark")]),
        ], scene: ["farm_ambience"]),
        Page(lines: [
            Line(text: "Pip and Max walked down the path into the forest.", cues: []),
            Line(text: "Birds were singing high up in the trees.", cues: [kw("Birds", "bird_chirp")]),
            Line(text: "Suddenly a big grey wolf jumped out from behind a rock.", cues: [Cue(word: "wolf", ids: Set(wolf), keyword: false)]),
            Line(text: "The wolf threw back his head and howled.", cues: [llm("howled", "wolf_howl")]),
            Line(text: "Max barked and barked until the wolf ran away.", cues: [llm("barked", "dog_bark")]),
        ], scene: ["forest_ambience", "wind_trees"]),
        Page(lines: [
            Line(text: "Then the sky grew dark and thunder rumbled.", cues: [kw("thunder", "thunder")]),
            Line(text: "Rain began to pour and the wind howled through the trees.", cues: [kw("Rain", "rain_light", "storm")]),
            Line(text: "They ran to a little cottage and knocked on the door.", cues: [kw("knocked", "door_knock")]),
            Line(text: "The old wooden door creaked open.", cues: [llm("creaked", "door_creak", "door_open")]),
        ], scene: ["storm", "rain_light", "wind"]),
        Page(lines: [
            Line(text: "Inside, a warm fire crackled and popped.", cues: []),
            Line(text: "Outside the window, an owl hooted in the night.", cues: [kw("owl", "owl_hoot")]),
            Line(text: "Tick tock went the clock, and Pip fell fast asleep.", cues: [kw("clock", "clock_tick")]),
            Line(text: "The end.", cues: []),
        ], scene: ["campfire", "night_ambience"]),
    ]

    static let chinese: [Page] = [
        Page(lines: [
            Line(text: "清晨，农场里的大公鸡喔喔地叫了起来。", cues: [kw("公鸡", "rooster_crow")]),
            Line(text: "小猪皮皮醒了，哼哼地伸了个懒腰。", cues: [llm("小猪", "pig_oink")]),
            Line(text: "奶牛哞哞叫，小羊咩咩叫。", cues: [kw("奶牛", "cow_moo"), kw("小羊", "sheep_baa")]),
            Line(text: "皮皮最好的朋友小狗旺财汪汪地跟它打招呼。", cues: [kw("小狗", "dog_bark")]),
        ], scene: ["farm_ambience"]),
        Page(lines: [
            Line(text: "吃完早饭，皮皮和旺财走进了大森林。", cues: []),
            Line(text: "小鸟在树上唱着歌。", cues: [kw("小鸟", "bird_chirp")]),
            Line(text: "突然，一只大灰狼从石头后面跳了出来。", cues: [Cue(word: "大灰狼", ids: Set(wolf), keyword: false)]),
            Line(text: "大灰狼仰起头，嗷呜嗷呜地叫。", cues: [llm("嗷呜", "wolf_howl")]),
            Line(text: "旺财冲着大灰狼大声叫，大灰狼吓得逃走了。", cues: [llm("大声叫", "dog_bark")]),
        ], scene: ["forest_ambience", "wind_trees"]),
        Page(lines: [
            Line(text: "这时天突然黑了，轰隆隆打雷了。", cues: [kw("打雷", "thunder")]),
            Line(text: "下起了大雨，风呼呼地刮着。", cues: [kw("大雨", "rain_light", "storm")]),
            Line(text: "它们跑到一座小木屋前，咚咚咚地敲门。", cues: [kw("咚咚", "door_knock")]),
            Line(text: "旧木门吱呀一声开了。", cues: [llm("吱呀", "door_creak", "door_open")]),
        ], scene: ["storm", "rain_light", "wind"]),
        Page(lines: [
            Line(text: "屋里的壁炉里，火苗噼里啪啦地响。", cues: []),
            Line(text: "窗外，猫头鹰在夜里咕咕叫。", cues: [kw("猫头鹰", "owl_hoot")]),
            Line(text: "时钟滴答滴答地走，皮皮很快就睡着了。", cues: [kw("时钟", "clock_tick")]),
            Line(text: "故事讲完了。", cues: []),
        ], scene: ["campfire", "night_ambience"]),
    ]
}

extension StoryScript {
    /// The Chinese story written Traditional.
    static let traditional: [Page] = chinese.map { page in
        Page(lines: page.lines.map { line in
            Line(text: ChineseScript.traditional(line.text), cues: line.cues.map {
                Cue(word: ChineseScript.traditional($0.word), ids: $0.ids, keyword: $0.keyword)
            })
        }, scene: page.scene)
    }

    /// Original stories in the new languages. Keyword cues are the starter
    /// words only (dog, thunder, rain); the rest is the LLM's.
    static let spanish: [Page] = [
        Page(lines: [
            Line(text: "Una mañana en la granja, el gallo cantó muy fuerte.", cues: [llm("gallo", "rooster_crow")]),
            Line(text: "Luna, la perrita, ladró para saludar.", cues: [kw("ladró", "dog_bark")]),
            Line(text: "Las vacas mugieron en el establo.", cues: [llm("mugieron", "cow_moo")]),
        ], scene: ["farm_ambience"]),
        Page(lines: [
            Line(text: "Después, el cielo se puso oscuro y retumbó un trueno.", cues: [kw("trueno", "thunder")]),
            Line(text: "Empezó la lluvia y el viento soplaba entre los árboles.", cues: [kw("lluvia", "rain_light", "storm")]),
            Line(text: "Corrieron a casa y llamaron a la puerta, toc toc.", cues: [llm("puerta", "door_knock")]),
        ], scene: ["storm", "rain_light", "wind"]),
        Page(lines: [
            Line(text: "Por la noche, un búho ululaba en el bosque.", cues: [llm("búho", "owl_hoot")]),
            Line(text: "Fin.", cues: []),
        ], scene: ["night_ambience", "forest_ambience", "campfire"]),
    ]

    static let japanese: [Page] = [
        Page(lines: [
            Line(text: "あさ、まきばでニワトリがコケコッコーとないた。", cues: [llm("ニワトリ", "rooster_crow")]),
            Line(text: "子犬のポチがげんきにほえた。", cues: [kw("子犬", "dog_bark")]),
            Line(text: "牛たちがモーモーとないた。", cues: [llm("モーモー", "cow_moo")]),
        ], scene: ["farm_ambience"]),
        Page(lines: [
            Line(text: "そのとき、空がくらくなって雷が鳴った。", cues: [kw("雷", "thunder")]),
            Line(text: "雨がザーザーふってきた。", cues: [kw("雨", "rain_light", "storm")]),
            Line(text: "みんなは小屋のドアをトントンとたたいた。", cues: [llm("トントン", "door_knock")]),
        ], scene: ["storm", "rain_light", "wind"]),
        Page(lines: [
            Line(text: "よる、森でフクロウがホーホーとないた。", cues: [llm("フクロウ", "owl_hoot")]),
            Line(text: "おしまい。", cues: []),
        ], scene: ["night_ambience", "forest_ambience"]),
    ]

    /// Keyword cues end on the keyword itself (狗, not 狗仔: the dog barks
    /// at 狗). A keyword that could start an excluded word (牛 of 牛奶, 雨
    /// of 雨傘) waits for the next characters, so where the reader's pace
    /// puts one last, the wording keeps a character after it, as the
    /// Mandarin story does.
    static let cantonese: [Page] = [
        Page(lines: [
            Line(text: "朝早，農場隻大雞公喔喔咁叫。", cues: [kw("雞公", "rooster_crow")]),
            Line(text: "豬仔皮皮瞓醒咗，伸咗個懶腰。", cues: [llm("豬仔", "pig_oink")]),
            Line(text: "啲奶牛哞哞叫，啲羊咩咩叫。", cues: [kw("奶牛", "cow_moo"), kw("羊", "sheep_baa")]),
            Line(text: "皮皮最好嘅朋友狗仔旺財汪汪聲同佢打招呼。", cues: [kw("狗", "dog_bark")]),
        ], scene: ["farm_ambience"]),
        Page(lines: [
            Line(text: "食完早餐，皮皮同旺財行入大森林。", cues: []),
            Line(text: "雀仔喺樹上面唱歌。", cues: [kw("雀仔", "bird_chirp")]),
            Line(text: "突然之間，一隻大灰狼由石頭後面跳咗出嚟。", cues: [Cue(word: "大灰狼", ids: Set(wolf), keyword: false)]),
            Line(text: "大灰狼仰起個頭，嗷嗚嗷嗚咁叫。", cues: [llm("嗷嗚", "wolf_howl")]),
            Line(text: "旺財對住大灰狼大聲吠，大灰狼嚇到走咗。", cues: [kw("吠", "dog_bark")]),
        ], scene: ["forest_ambience", "wind_trees"]),
        Page(lines: [
            Line(text: "呢個時候天突然黑晒，轟隆隆行雷。", cues: [kw("行雷", "thunder")]),
            Line(text: "天落起大雨，風呼呼咁吹。", cues: [kw("大雨", "rain_light", "storm")]),
            Line(text: "佢哋跑到一間小木屋門口，咚咚咚咁拍門。", cues: [kw("咚咚", "door_knock")]),
            Line(text: "舊木門吱呀一聲打開咗。", cues: [llm("吱呀", "door_creak", "door_open")]),
        ], scene: ["storm", "rain_light", "wind"]),
        Page(lines: [
            Line(text: "屋入面嘅壁爐，火苗噼里啪啦咁響。", cues: []),
            Line(text: "窗外面，貓頭鷹喺夜晚咕咕叫。", cues: [kw("貓頭鷹", "owl_hoot")]),
            Line(text: "時鐘滴答滴答咁行，皮皮好快就瞓著咗。", cues: [kw("時鐘", "clock_tick")]),
            Line(text: "個故事講完喇。", cues: []),
        ], scene: ["campfire", "night_ambience"]),
    ]
}

// MARK: - Stand-ins

/// Reads the story the way speech recognition reports it: a word (Chinese:
/// two characters) at a time, no punctuation, a short pause after each
/// sentence and a longer one at each page turn. Remembers when each
/// character of the transcript was heard.
private final class PacedReader: SpeechRecognizing {
    private(set) var transcript = ""
    private(set) var state: ListeningState = .ready
    var onTranscriptUpdate: ((String) -> Void)?
    var onStateChange: ((ListeningState) -> Void)?
    var onNote: ((SpeechNote) -> Void)?
    var contextualStrings: [String] = []

    struct Token {
        let text: String
        let pauseAfter: TimeInterval
        let line: Int
    }

    let language: ReadingLanguage
    private(set) var tokens: [Token] = []
    /// Where each line starts in the transcript.
    private(set) var lineStarts: [Int] = []
    /// When the transcript reached each length.
    private(set) var heard: [(length: Int, time: Date)] = []
    private(set) var startedAt = Date()
    private var index = 0
    private let interval: TimeInterval

    var isFinished: Bool { index >= tokens.count }

    init(story: [StoryScript.Page], language: ReadingLanguage, tokensPerSecond: Double) {
        self.language = language
        interval = 1 / tokensPerSecond
        var lineNumber = 0
        for (pageIndex, page) in story.enumerated() {
            for (lineIndex, line) in page.lines.enumerated() {
                let isPageEnd = lineIndex == page.lines.count - 1 && pageIndex < story.count - 1
                let words = Self.spokenTokens(line.text, language: language)
                for (wordIndex, word) in words.enumerated() {
                    let last = wordIndex == words.count - 1
                    tokens.append(Token(text: word, pauseAfter: last ? (isPageEnd ? 2.5 : 0.7) : 0, line: lineNumber))
                }
                lineNumber += 1
            }
        }
    }

    static func spokenTokens(_ text: String, language: ReadingLanguage) -> [String] {
        let plain = String(text.filter { !$0.isPunctuation })
        if language.isCharacterBased {
            let characters = Array(plain.filter { !$0.isWhitespace })
            return stride(from: 0, to: characters.count, by: 2).map { String(characters[$0..<min($0 + 2, characters.count)]) }
        }
        return plain.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The transcript as a line's text appears in it.
    static func spoken(_ text: String, language: ReadingLanguage) -> String {
        spokenTokens(text, language: language).joined(separator: language.isCharacterBased ? "" : " ")
    }

    func requestPermissions() async -> Bool { true }

    func start(language _: ReadingLanguage) async throws {
        state = .listening
        onStateChange?(.listening)
        startedAt = Date()
        scheduleNext(after: interval)
    }

    func stop() { index = tokens.count }

    private func scheduleNext(after delay: TimeInterval) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, self.index < self.tokens.count else { return }
            let token = self.tokens[self.index]
            if self.lineStarts.count == token.line {
                self.lineStarts.append(self.transcript.isEmpty ? 0 : self.transcript.count + (self.language.isCharacterBased ? 0 : 1))
            }
            self.transcript += (self.transcript.isEmpty || self.language.isCharacterBased ? "" : " ") + token.text
            self.heard.append((self.transcript.count, Date()))
            self.index += 1
            self.onTranscriptUpdate?(self.transcript)
            self.scheduleNext(after: self.interval + token.pauseAfter)
        }
    }

    /// When the transcript first reached `length` characters.
    func time(atLength length: Int) -> Date? {
        heard.first { $0.length >= length }?.time
    }
}

/// Records what would have played, and when.
private final class TimedPlayer: SoundEffectPlaying {
    struct Play {
        let id: String
        let time: Date
        let downloaded: Bool
    }

    private(set) var plays: [Play] = []
    private(set) var scenes: [(ids: [String], time: Date)] = []
    var downloaded: (String) -> Bool = { _ in true }
    var onDownload: ((SoundDownload) -> Void)?
    var onAmbienceEnded: ((String) -> Void)?

    func play(event: StoryEvent) { plays.append(Play(id: event.soundID, time: Date(), downloaded: downloaded(event.soundID))) }
    func setAmbience(_ events: [StoryEvent]) { scenes.append((events.map(\.soundID).sorted(), Date())) }
    func noteSpeechActivity() {}
    func stopAll() {}
    func setVolume(_: Float) {}
}

// MARK: - Report

private struct StoryReport {
    struct Hit {
        let line: Int
        let cue: StoryScript.Cue
        let play: TimedPlayer.Play?
        let latency: TimeInterval?
    }

    let story: [StoryScript.Page]
    let reader: PacedReader
    let player: TimedPlayer
    let logs: [AnalysisLog]

    private(set) var hits: [Hit] = []
    private(set) var extras: [TimedPlayer.Play] = []
    private(set) var repeats: [String] = []

    var requiredMisses: [String] {
        hits.filter { $0.cue.keyword && $0.play == nil }.map { "line \($0.line + 1) “\($0.cue.word)” → \($0.cue.ids.sorted().joined(separator: "/"))" }
    }

    var lateKeywordHits: [String] {
        hits.filter { $0.cue.keyword && ($0.latency ?? 0) > 0.3 }.map { "line \($0.line + 1) “\($0.cue.word)” \(Self.seconds($0.latency))" }
    }

    private var lines: [StoryScript.Line] { story.flatMap(\.lines) }

    init(story: [StoryScript.Page], reader: PacedReader, player: TimedPlayer, logs: [AnalysisLog]) {
        self.story = story
        self.reader = reader
        self.player = player
        self.logs = logs

        var used = Set<Int>()
        let transcript = reader.transcript.lowercased()
        for (lineIndex, line) in story.flatMap(\.lines).enumerated() {
            guard lineIndex < reader.lineStarts.count else { break }
            let lineStart = reader.lineStarts[lineIndex]
            for cue in line.cues {
                // When the cue's words were heard.
                let searchFrom = transcript.index(transcript.startIndex, offsetBy: min(lineStart, transcript.count))
                let word = PacedReader.spoken(cue.word, language: reader.language).lowercased()
                guard let range = transcript.range(of: word, range: searchFrom..<transcript.endIndex),
                      let heardAt = reader.time(atLength: transcript.distance(from: transcript.startIndex, to: range.upperBound))
                else {
                    hits.append(Hit(line: lineIndex, cue: cue, play: nil, latency: nil))
                    continue
                }
                let match = player.plays.enumerated().first { index, play in
                    !used.contains(index) && cue.ids.contains(play.id)
                        && play.time >= heardAt.addingTimeInterval(-0.5) && play.time <= heardAt.addingTimeInterval(8)
                }
                if let match { used.insert(match.offset) }
                hits.append(Hit(line: lineIndex, cue: cue, play: match?.element, latency: match.map { $0.element.time.timeIntervalSince(heardAt) }))
            }
        }
        extras = player.plays.enumerated().filter { !used.contains($0.offset) }.map(\.element)

        // The same sound twice within two seconds is one mention played twice.
        for (index, play) in player.plays.enumerated() {
            if let previous = player.plays[..<index].last(where: { $0.id == play.id }),
               play.time.timeIntervalSince(previous.time) < 2 {
                repeats.append("\(play.id) at \(Self.seconds(play.time.timeIntervalSince(reader.startedAt)))")
            }
        }
    }

    func text(title: String) -> String {
        var out: [String] = ["", "=========== \(title) ===========", "Time is seconds since reading started; lag is from the word being heard to the sound starting.", ""]
        var lineNumber = 0
        for (pageIndex, page) in story.enumerated() {
            out.append("— Page \(pageIndex + 1) —")
            for line in page.lines {
                let start = lineNumber < reader.lineStarts.count ? reader.time(atLength: reader.lineStarts[lineNumber] + 1) : nil
                out.append(String(format: "%5@  %@", start.map { Self.seconds($0.timeIntervalSince(reader.startedAt)) } ?? "—", line.text))
                for hit in hits where hit.line == lineNumber {
                    let kind = hit.cue.keyword ? "keyword" : "LLM"
                    if let play = hit.play {
                        let via = method(of: play)
                        let download = play.downloaded ? "" : " (not downloaded yet: first play waits for the file)"
                        out.append("         ✓ “\(hit.cue.word)” → \(play.id), lag \(Self.seconds(hit.latency)) via \(via)\(download)")
                    } else {
                        out.append("         ✗ “\(hit.cue.word)” → expected \(hit.cue.ids.sorted().joined(separator: "/")) [\(kind)] — nothing played")
                    }
                }
                let lineEnd = lineNumber + 1 < reader.lineStarts.count ? (reader.time(atLength: reader.lineStarts[lineNumber + 1] + 1) ?? .distantFuture) : .distantFuture
                if let start {
                    for play in extras where play.time >= start && play.time < lineEnd {
                        out.append("         + extra: \(play.id) at \(Self.seconds(play.time.timeIntervalSince(reader.startedAt))) via \(method(of: play))")
                    }
                }
                lineNumber += 1
            }
            if let end = pageEndTime(pageIndex) {
                let scene = player.scenes.last { $0.time <= end.addingTimeInterval(1) }?.ids ?? []
                let fits = !page.scene.isDisjoint(with: scene)
                out.append("         scene at page end: \(scene.isEmpty ? "(none)" : scene.joined(separator: ", ")) \(fits ? "✓" : "✗ expected one of \(page.scene.sorted().joined(separator: "/"))")")
            }
        }

        let total = hits.count
        let found = hits.filter { $0.play != nil }.count
        let keywordHits = hits.filter { $0.cue.keyword }
        let llmHits = hits.filter { !$0.cue.keyword }
        let llmLags = llmHits.compactMap(\.latency)
        out.append("")
        out.append("Summary: \(found)/\(total) expected sounds played · keyword \(keywordHits.filter { $0.play != nil }.count)/\(keywordHits.count) · LLM \(llmHits.filter { $0.play != nil }.count)/\(llmHits.count)")
        if !llmLags.isEmpty {
            out.append("LLM lag: median \(Self.seconds(llmLags.sorted()[llmLags.count / 2])), max \(Self.seconds(llmLags.max()))")
        }
        out.append("Extra sounds: \(extras.count) · repeats: \(repeats.isEmpty ? "none" : repeats.joined(separator: ", "))")

        out.append("")
        out.append("Analysis log (oldest first):")
        for log in logs.reversed() {
            let at = Self.seconds(log.timestamp.timeIntervalSince(reader.startedAt))
            let sounds = log.soundIDs.isEmpty ? "" : " → " + log.soundIDs.joined(separator: ", ")
            let note = log.note.map { " [\($0)]" } ?? ""
            out.append("  \(at) \(log.method.rawValue) wait \(log.waitMs)ms + \(log.analysisMs)ms\(sounds)\(note) «\(log.inputText.suffix(60))»")
        }
        out.append("=========== end of \(title) ===========")
        return out.joined(separator: "\n")
    }

    private func pageEndTime(_ pageIndex: Int) -> Date? {
        let linesBefore = story.prefix(pageIndex + 1).reduce(0) { $0 + $1.lines.count }
        if linesBefore < reader.lineStarts.count {
            return reader.time(atLength: reader.lineStarts[linesBefore])
        }
        return reader.heard.last?.time.addingTimeInterval(3)
    }

    /// Which path played a sound: the log entry that names it closest in time.
    private func method(of play: TimedPlayer.Play) -> String {
        logs.filter { $0.soundIDs.contains(play.id) }
            .min { abs($0.timestamp.timeIntervalSince(play.time)) < abs($1.timestamp.timeIntervalSince(play.time)) }
            .map(\.method.rawValue) ?? "?"
    }

    static func seconds(_ value: TimeInterval?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1fs", value)
    }
}

// MARK: - Real speech recognition stand-in

/// Plays an audio file into Apple's speech recognition at real-time speed,
/// as the microphone would, restarting when a recognition task ends (like
/// the app's recognizer). Remembers when each word was spoken in the audio
/// and when the transcript showed it.
private final class RecordedSpeech: SpeechRecognizing {
    private(set) var transcript = ""
    private(set) var state: ListeningState = .ready
    var onTranscriptUpdate: ((String) -> Void)?
    var onStateChange: ((ListeningState) -> Void)?
    var onNote: ((SpeechNote) -> Void)?
    var contextualStrings: [String] = []

    let language: ReadingLanguage
    private let file: AVAudioFile
    private let recognizer: SFSpeechRecognizer
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var timer: Timer?
    private var accumulated = ""
    private var requestStart: TimeInterval = 0
    private var audioDone = false

    private(set) var startedAt = Date()
    private(set) var isFinished = false
    /// The final text, a character at a time, with when it was spoken.
    private(set) var spoken: [(character: Character, audioTime: TimeInterval)] = []
    /// Every transcript the app was given, and when.
    private(set) var updates: [(time: Date, text: String)] = []
    private(set) var restarts = 0
    private(set) var mode = ""
    private var onDevice = false

    init(url: URL, language: ReadingLanguage) throws {
        self.language = language
        file = try AVAudioFile(forReading: url)
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.speechLocales[0])) else {
            throw XCTSkip("No recognizer for \(language)")
        }
        self.recognizer = recognizer
    }

    func requestPermissions() async -> Bool { true }

    func start(language _: ReadingLanguage) async throws {
        state = .listening
        onStateChange?(.listening)
        startedAt = Date()
        // The simulator's on-device model returns nothing, so Apple's
        // servers are used unless PAGECHIME_STORY_ON_DEVICE is set (on a phone).
        onDevice = ProcessInfo.processInfo.environment["PAGECHIME_STORY_ON_DEVICE"] != nil && recognizer.supportsOnDeviceRecognition
        mode = onDevice ? "on device" : "Apple servers"
        startRequest()
        let chunk = AVAudioFrameCount(file.processingFormat.sampleRate / 10)
        // start() runs off the main thread; the timer needs the main run loop.
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            guard let buffer = AVAudioPCMBuffer(pcmFormat: self.file.processingFormat, frameCapacity: chunk),
                  (try? self.file.read(into: buffer, frameCount: chunk)) != nil, buffer.frameLength > 0 else {
                timer.invalidate()
                self.audioDone = true
                self.request?.endAudio()
                return
            }
            self.request?.append(buffer)
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        task?.cancel()
        isFinished = true
    }

    private var audioPosition: TimeInterval { Double(file.framePosition) / file.processingFormat.sampleRate }

    private func startRequest() {
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = onDevice
        // The app hints its keywords to recognition; so does this.
        request.contextualStrings = contextualStrings
        self.request = request
        requestStart = audioPosition
        let start = requestStart
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, !self.isFinished else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    let separator = self.accumulated.isEmpty || self.language.isCharacterBased ? "" : " "
                    let full = self.accumulated + separator + text
                    self.transcript = full
                    self.updates.append((Date(), full))
                    self.onTranscriptUpdate?(full)
                    if result.isFinal {
                        if !self.spoken.isEmpty, !self.language.isCharacterBased { self.spoken.append((" ", self.spoken.last!.audioTime)) }
                        for (index, segment) in result.bestTranscription.segments.enumerated() {
                            if index > 0, !self.language.isCharacterBased { self.spoken.append((" ", start + segment.timestamp)) }
                            for character in segment.substring {
                                self.spoken.append((character, start + segment.timestamp + segment.duration))
                            }
                        }
                        self.accumulated = full
                        if self.audioDone { self.isFinished = true } else { self.restarts += 1; self.startRequest() }
                        return
                    }
                }
                if error != nil {
                    if self.audioDone { self.isFinished = true } else { self.restarts += 1; self.startRequest() }
                }
            }
        }
    }
}

private struct RecordedReport {
    let story: [StoryScript.Page]
    let speech: RecordedSpeech
    let player: TimedPlayer
    let logs: [AnalysisLog]

    private func normalized(_ text: String) -> String {
        String(text.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    var text: String {
        var out = ["", "=========== Speech recognition: \(speech.language.displayName) story (\(speech.mode), \(speech.restarts) restarts) ===========",
                   "Heard = from the word being spoken to it showing in the transcript; then = from showing to the sound starting.", ""]
        let spokenText = String(speech.spoken.map(\.character))
        out.append("Recognized: " + spokenText)
        out.append("")

        // Normalized text with, for each character, when it was spoken.
        let kept = speech.spoken.filter { $0.character.isLetter || $0.character.isNumber }
        let flat = String(kept.map(\.character)).lowercased()
        var searchFrom = flat.startIndex
        var used = Set<Int>()
        var heardLags: [TimeInterval] = []
        for line in story.flatMap(\.lines) {
            for cue in line.cues {
                let word = normalized(cue.word)
                guard let range = flat.range(of: word, range: searchFrom..<flat.endIndex) else {
                    out.append("✗ “\(cue.word)” not recognized (line: \(line.text))")
                    continue
                }
                searchFrom = range.upperBound
                let endIndex = flat.distance(from: flat.startIndex, to: range.upperBound) - 1
                let spokenAt = speech.startedAt.addingTimeInterval(kept[endIndex].audioTime)
                let occurrence = flat[..<range.upperBound].components(separatedBy: word).count - 1
                let shownAt = speech.updates.first { normalized($0.text).components(separatedBy: word).count - 1 >= occurrence }?.time
                let heard = shownAt.map { $0.timeIntervalSince(spokenAt) }
                if let heard { heardLags.append(heard) }
                let play = player.plays.enumerated().first { index, play in
                    !used.contains(index) && cue.ids.contains(play.id) && play.time >= (shownAt ?? spokenAt).addingTimeInterval(-0.5)
                        && play.time <= (shownAt ?? spokenAt).addingTimeInterval(8)
                }
                if let play { used.insert(play.offset) }
                var then: TimeInterval?
                if let played = play?.element.time, let shownAt { then = played.timeIntervalSince(shownAt) }
                out.append(String(format: "%@ “%@” heard %@, then %@ → %@", play == nil ? "✗" : "✓", cue.word,
                                  seconds(heard), seconds(then), play?.element.id ?? "nothing played"))
            }
        }
        if !heardLags.isEmpty {
            out.append("")
            out.append("Recognition lag: median \(seconds(heardLags.sorted()[heardLags.count / 2])), max \(seconds(heardLags.max()))")
        }
        let extras = player.plays.enumerated().filter { !used.contains($0.offset) }.map { "\($0.element.id) at \(seconds($0.element.time.timeIntervalSince(speech.startedAt)))" }
        out.append("Other sounds: " + (extras.isEmpty ? "none" : extras.joined(separator: ", ")))
        out.append("Notes: " + logs.reversed().compactMap { log in log.method == .info || log.method == .error ? (log.note ?? "") : nil }.joined(separator: " | "))
        out.append("=========== end ===========")
        return out.joined(separator: "\n")
    }

    private func seconds(_ value: TimeInterval?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1fs", value)
    }
}
