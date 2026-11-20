import Combine
import Foundation
import SwiftUI

/// When newly read text is sent for LLM analysis. Each call repeats the
/// whole sound catalog, so fewer, longer segments cost less; sending early
/// when a cloud sound is named keeps those sounds on time.
struct SegmentPolicy {
    /// Send at once when this much new text has built up.
    var maxChars: Int
    /// Send at once when the new text names a cloud sound and is at least
    /// this long (a few words after the name help the LLM).
    var hotWordMinChars: Int
    /// After the reader pauses this long, send if at least this much is new.
    /// Short pauses are often mid-sentence; longer ones end a sentence.
    var pauseTiers: [(delay: TimeInterval, minChars: Int)]

    static func standard(for language: ReadingLanguage) -> SegmentPolicy {
        switch language {
        case .chinese:
            // Chinese recognition has no punctuation and no spaces, and
            // sound names are English, so pauses and length decide.
            return SegmentPolicy(maxChars: 20, hotWordMinChars: .max, pauseTiers: [(0.6, 10), (1.2, 4), (2.5, 1)])
        default:
            return SegmentPolicy(maxChars: 60, hotWordMinChars: 12, pauseTiers: [(0.6, 30), (1.2, 12), (2.5, 1)])
        }
    }
}

/// One story, from the first page to "The end".
struct StoryProgress: Equatable {
    var startedAt: Date
    var endedAt: Date?
    /// Pages opened while reading.
    var pages = 0
    var soundCount = 0
    /// Each sound once, in the order it first played.
    var soundIDs: [String] = []
}

/// A sound on the scanned page, set off when the reader says its phrase.
/// Whether a sound that was set off is actually being heard.
enum SoundStatus: Equatable {
    case playing
    /// Not on the device yet; downloading.
    case downloading
    /// Arrived too late for this moment; it plays instantly next time.
    case nextTime
    /// Couldn't be downloaded; tried again next time.
    case failed
}

/// What the reader should know while reading (why something is silent,
/// and what happens next).
enum ReadingNotice: Equatable {
    /// The PageChime server can't be reached.
    case offline
    /// The server answered with an error.
    case serviceTrouble
    /// Speech recognition stalled and is starting again.
    case listeningAgain
    /// The library has no sound for this phrase yet ("" when unknown).
    case noSoundYet(phrase: String)
    /// A sound set off isn't on the device yet and is downloading.
    case downloading(soundID: String)
    /// It arrived after its moment; it plays instantly next time.
    case downloadedLate(soundID: String)
    /// It couldn't be downloaded; tried again next time.
    case downloadFailed(soundID: String)

    /// A notice doesn't replace a more important one.
    fileprivate var priority: Int {
        switch self {
        case .offline, .serviceTrouble: return 3
        case .listeningAgain: return 2
        case .downloading, .downloadedLate, .downloadFailed: return 1
        case .noSoundYet: return 0
        }
    }
}

private struct PageCue {
    let soundID: String
    /// Normalized phrases, any of which fires the cue: the whole trigger and,
    /// for long ones, its end, in case recognition garbles the start.
    let patterns: [String]
    var fired = false
}

@MainActor
final class ReadingSessionViewModel: ObservableObject {
    @Published var language: ReadingLanguage = .english
    @Published var state: ListeningState = .ready
    @Published var transcript: String = ""
    @Published var recentEffects: [StoryEvent] = []
    @Published var volume: Float = 0.4
    @Published var analysisLogs: [AnalysisLog] = []
    /// The photographed book, page by page, as it's being prepared.
    @Published private(set) var bookPages: [BookPage] = []
    /// The page being read (1-based), when there's a book.
    @Published private(set) var currentPageNumber: Int?
    /// The server is looking over the whole book.
    @Published private(set) var isUnderstandingBook = false
    /// Of the book's sounds, how many are on the phone.
    @Published private(set) var bookDownloads: BookDownloads?
    /// How many of the page's cues have played since it was opened.
    @Published private(set) var firedCueCount = 0
    @Published private(set) var isPaused = false
    @Published private(set) var story: StoryProgress?
    /// Ambience beds playing now.
    @Published private(set) var sceneIDs: [String] = []
    /// The latest one-shot sound (ambience shows in `sceneIDs` instead).
    @Published private(set) var lastOneShot: StoryEvent?
    /// Whether the sounds set off are being heard, by sound ID (missing:
    /// playing, or not asked for).
    @Published private(set) var soundStatus: [String: SoundStatus] = [:]
    @Published private(set) var notice: ReadingNotice?

    var currentTime: () -> Date = { Date() }
    /// Whether page pictures are sent for analysis (Settings).
    var analyzesPictures: Bool {
        get { UserDefaults.standard.object(forKey: Self.analyzePicturesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.analyzePicturesKey) }
    }
    static let analyzePicturesKey = "analyzePictures"
    var segmentPolicy: (ReadingLanguage) -> SegmentPolicy = SegmentPolicy.standard

    private let speechService: SpeechRecognizing
    private let eventEngine: StoryEventEngine
    private let soundPlayer: SoundEffectPlaying
    private let llmService: SoundMatching
    private let soundCache: SoundCache
    private let catalog: SoundCatalogProviding
    private let prefetcher: SoundPrefetching?
    private let pageAnalyzer: PageAnalyzing?
    private let bookPreparer: BookPreparer
    private var sessionID: UInt = 0
    private var downloadObserver: NSObjectProtocol?

    /// Keyword occurrences already handled, by sound and where the keyword
    /// ends in the transcript, so a word plays once however often the
    /// transcript tail is re-scanned or revised.
    private var heardKeywords: [(soundID: String, end: Int)] = []
    /// Transcript length already handed to cache/LLM analysis.
    private var dispatchedLength = 0
    private var segmentWorkItem: DispatchWorkItem?
    /// Re-checks keywords held back at the end of the transcript once
    /// recognition stops adding words.
    private var keywordSettleWorkItem: DispatchWorkItem?
    private let keywordSettleDelay: TimeInterval = 0.4
    private var noticeWorkItem: DispatchWorkItem?
    private var llmTasks: [UUID: Task<Void, Never>] = [:]

    private var cooldowns: [String: Date] = [:]
    /// Transcript position at which each sound last played, so a late LLM
    /// result doesn't replay a sound the keyword path already covered.
    private var lastPlayedPosition: [String: Int] = [:]
    /// The same, by what makes the sound ("wolf"), across its sounds.
    private var lastEntityPosition: [String: Int] = [:]
    /// Ambience beds the LLM last chose for the scene.
    private var currentScene: Set<String> = []

    private var pageCues: [PageCue] = []
    /// The page cues were armed from, to re-arm when it changes (finished
    /// preparing, or retaken).
    private var armedPage: BookPage?
    /// Pages opened in this story, for the recap.
    private var openedPages: Set<Int> = []

    private let cooldownInterval: TimeInterval = 3
    /// One-shot sounds from an LLM result older than this are dropped:
    /// by then the reader has moved on. Ambience is still applied.
    private let staleResultThreshold: TimeInterval = 4
    /// Characters of earlier story sent along with each segment.
    private let contextLength = 300

    var isListening: Bool { state == .listening }
    private var isStartingOrListening: Bool { state == .starting || state == .listening }

    init(
        speechService: SpeechRecognizing = SpeechRecognizerService(),
        eventEngine: StoryEventEngine = StoryEventEngine(),
        soundPlayer: SoundEffectPlaying = SoundEffectPlayer(),
        llmService: SoundMatching = BackendSoundMatcher(),
        soundCache: SoundCache = SoundCache(),
        catalog: SoundCatalogProviding = SoundLibrary.shared,
        prefetcher: SoundPrefetching? = SoundLibrary.shared,
        pageAnalyzer: PageAnalyzing? = Backend.shared == nil ? nil : BackendSoundMatcher(),
        textRecognizer: PageTextRecognizing = VisionTextRecognizer()
    ) {
        self.speechService = speechService
        self.eventEngine = eventEngine
        self.soundPlayer = soundPlayer
        self.llmService = llmService
        self.soundCache = soundCache
        self.catalog = catalog
        self.prefetcher = prefetcher
        self.pageAnalyzer = pageAnalyzer
        self.bookPreparer = BookPreparer(textRecognizer: textRecognizer, pageAnalyzer: pageAnalyzer, catalog: catalog)
        setupCallbacks()
        setupBookCallbacks()
    }

    deinit {
        if let downloadObserver { NotificationCenter.default.removeObserver(downloadObserver) }
    }

    // MARK: - User Actions

    func toggleListening() {
        if isStartingOrListening {
            stopSession()
        } else {
            Task { await startSession() }
        }
    }

    func changeLanguage(_ newLanguage: ReadingLanguage) {
        let wasListening = isStartingOrListening
        if wasListening { stopSession() }
        // Cue phrases are normalized per language, and pages are read in it.
        if !bookPages.isEmpty { closeBook() }
        language = newLanguage
        if wasListening {
            Task { await startSession() }
        }
    }

    func updateVolume(_ newVolume: Float) {
        volume = newVolume
        soundPlayer.setVolume(newVolume)
    }

    func clearLogs() {
        analysisLogs.removeAll()
    }

    // MARK: - Story

    func beginStory() {
        if story == nil { story = StoryProgress(startedAt: currentTime()) }
    }

    /// Starts reading the current page from its beginning.
    func startReading() {
        beginStory()
        isPaused = false
        Task { await startSession(resetCues: true) }
    }

    /// Stops listening but keeps the story and which cues already played.
    func pauseReading() {
        guard isStartingOrListening else { return }
        stopSession()
        isPaused = true
    }

    func resumeReading() {
        isPaused = false
        Task { await startSession(resetCues: false) }
    }

    func endStory() {
        if isStartingOrListening { stopSession() }
        isPaused = false
        story?.endedAt = currentTime()
    }

    /// Back to a blank slate for the next story.
    func resetStory() {
        if isStartingOrListening { stopSession() }
        isPaused = false
        story = nil
        closeBook()
    }

    // MARK: - Book

    var canScanPages: Bool { pageAnalyzer != nil }

    /// The page being read.
    var page: BookPage? {
        guard let number = currentPageNumber, bookPages.indices.contains(number - 1) else { return nil }
        return bookPages[number - 1]
    }

    /// Starts a new book from its photos, one page each, and opens page 1.
    func prepareBook(_ images: [UIImage]) async {
        closeBook()
        beginStory()
        let work = bookPreparer.append(images)
        showPage(1)
        await bookPreparer.prepare(work, language: language)
    }

    /// Photos of further pages, added to the end of the book.
    func addPages(_ images: [UIImage]) async {
        await bookPreparer.add(images, language: language)
    }

    /// A new photo of one page.
    func retakePage(_ number: Int, with image: UIImage) async {
        await bookPreparer.replace(page: number, with: image, language: language)
    }

    /// Asks the server again for a page whose analysis failed.
    func retryPage(_ number: Int) async {
        await bookPreparer.retry(page: number, language: language)
    }

    /// Opens a page: its cues are armed, and its scene starts if reading.
    func showPage(_ number: Int) {
        guard bookPages.indices.contains(number - 1) else { return }
        let turnedForward = currentPageNumber.map { number == $0 + 1 } ?? false
        currentPageNumber = number
        if openedPages.insert(number).inserted, story != nil {
            story?.pages = openedPages.count
        }
        armCurrentPage()
        // Turning to the next page keeps the scene unless the page sets its
        // own; jumping back starts the scene that page opened in.
        let scene = turnedForward ? page?.ambience : scene(atPage: number)
        if isListening, let scene {
            applyScene(Set(scene), sourceText: "")
        }
        // A page of pictures only may have a sound for turning to it.
        if isListening, let arrival = page?.arrival, !(page?.hasWords ?? true) {
            if playSound(arrival, sourceText: "", position: transcript.count) {
                appendLog(text: "", method: .page, waitMs: 0, analysisMs: 0, soundIDs: [arrival], note: "page \(number): picture only")
            }
        }
        // This page's sounds and the next one's, before they're reached.
        let next = bookPages.indices.contains(number) ? bookPages[number] : nil
        prefetcher?.prefetch((page?.soundIDs ?? []) + (page?.upcoming ?? []) + (next?.soundIDs ?? []))
    }

    func nextPage() {
        if let number = currentPageNumber { showPage(number + 1) }
    }

    func previousPage() {
        if let number = currentPageNumber { showPage(number - 1) }
    }

    func closeBook() {
        bookPreparer.reset()
        bookDownloads = nil
        currentPageNumber = nil
        openedPages = []
        pageCues = []
        armedPage = nil
        firedCueCount = 0
        speechService.contextualStrings = TriggerLibrary.contextualStrings(for: language)
    }

    private func setupBookCallbacks() {
        bookPreparer.currentTime = { [unowned self] in self.currentTime() }
        bookPreparer.analyzesPictures = { [unowned self] in self.analyzesPictures }
        bookPreparer.onChange = { [weak self] pages in
            guard let self else { return }
            self.bookPages = pages
            self.isUnderstandingBook = self.bookPreparer.isUnderstandingBook
            self.updateBookDownloads()
            // The open page finished preparing, or was retaken.
            if let page = self.page, page != self.armedPage {
                self.armCurrentPage(startingScene: true)
            }
        }
        bookPreparer.onPageReady = { [weak self] page, analysisMs in
            guard let self else { return }
            // Download the book's sounds while it's still being prepared.
            self.prefetcher?.prefetch(page.soundIDs + page.upcoming)
            self.appendLog(
                text: page.text, method: .page, waitMs: 0, analysisMs: analysisMs, soundIDs: page.cues.map(\.soundID),
                note: "page \(page.number): \(page.cues.count) cues"
                    + (page.ambience.map { $0.isEmpty ? "" : ", scene: " + $0.joined(separator: ", ") } ?? "")
            )
        }
        bookPreparer.onOverview = { [weak self] overview, analysisMs in
            guard let self else { return }
            self.prefetcher?.prefetch(overview.sounds)
            self.appendLog(
                text: overview.brief, method: .page, waitMs: 0, analysisMs: analysisMs, soundIDs: [],
                note: "book: \(overview.sounds.count) sounds"
            )
        }
        downloadObserver = NotificationCenter.default.addObserver(forName: SoundLibrary.didDownload, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateBookDownloads() }
        }
        bookPreparer.onPageFailed = { [weak self] page, error in
            self?.appendLog(text: page.text, method: .error, waitMs: 0, analysisMs: 0, soundIDs: [], note: "page \(page.number): \(error)")
        }
    }

    /// Every sound the book needs, and how many are on the phone.
    private func updateBookDownloads() {
        guard !bookPages.isEmpty, let prefetcher else {
            bookDownloads = nil
            return
        }
        var seen = Set<String>()
        let ids = ((bookPreparer.overview?.sounds ?? []) + bookPages.flatMap(\.soundIDs)).filter { seen.insert($0).inserted }
        let downloads = BookDownloads(ready: ids.filter(prefetcher.isOnDevice).count, total: ids.count)
        if downloads != bookDownloads { bookDownloads = downloads }
    }

    /// Arms the open page's cues from the start of the page.
    private func armCurrentPage(startingScene: Bool = false) {
        let page = page
        let wasArmed = armedPage?.number == page?.number && armedPage?.cues == page?.cues
        armedPage = page
        guard !wasArmed else { return }
        pageCues = (page?.cues ?? []).compactMap { Self.makeCue($0, language: language) }
        firedCueCount = 0
        // Help recognition with the page's own phrases (used from the next restart).
        speechService.contextualStrings = Array(
            ((page?.cues ?? []).map(\.trigger) + TriggerLibrary.contextualStrings(for: language)).prefix(100)
        )
        // A page that finished preparing while open starts its scene now.
        if startingScene, isListening, let page, page.isSettled, let ambience = page.ambience, !ambience.isEmpty {
            applyScene(Set(ambience), sourceText: "")
        }
    }

    /// The scene a page opens in: its own, or the last one set before it
    /// (by an earlier page, or a background-sound cue partway down one).
    private func scene(atPage number: Int) -> [String]? {
        guard bookPages.indices.contains(number - 1) else { return nil }
        if let ambience = bookPages[number - 1].ambience { return ambience }
        for index in stride(from: number - 2, through: 0, by: -1) {
            if let cue = bookPages[index].cues.last(where: \.isAmbience) { return [cue.soundID] }
            if let ambience = bookPages[index].ambience { return ambience }
        }
        return nil
    }

    private static func makeCue(_ match: BookPage.Cue, language: ReadingLanguage) -> PageCue? {
        let whole = SoundCache.normalize(match.trigger, language: language)
        guard whole.count >= 2 else { return nil }
        var patterns = [whole]
        if language == .chinese {
            if whole.count >= 6 { patterns.append(String(whole.suffix(4))) }
        } else {
            let words = match.trigger.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.count >= 4 {
                patterns.append(SoundCache.normalize(words.suffix(3).joined(separator: " "), language: language))
            }
        }
        return PageCue(soundID: match.soundID, patterns: patterns)
    }

    /// Plays page cues whose phrase was just read. Each fires once per reading.
    private func runPageCues(_ text: String) {
        guard pageCues.contains(where: { !$0.fired }) else { return }
        // The longest trigger is 80 characters; look a little further back.
        let tail = SoundCache.normalize(String(text.suffix(120)), language: language)
        var played: [String] = []
        for index in pageCues.indices where !pageCues[index].fired {
            guard pageCues[index].patterns.contains(where: { tail.contains($0) }) else { continue }
            pageCues[index].fired = true
            let soundID = pageCues[index].soundID
            if catalog.info(for: soundID)?.isAmbience == true {
                applyScene([soundID], sourceText: text)
                played.append(soundID)
            } else if playSound(soundID, sourceText: text, position: text.count) {
                played.append(soundID)
            }
        }
        firedCueCount = pageCues.filter(\.fired).count
        if !played.isEmpty {
            appendLog(text: String(text.suffix(60)), method: .page, waitMs: 0, analysisMs: 0, soundIDs: played)
        }
    }

    // MARK: - Session Lifecycle

    private func startSession(resetCues: Bool = true) async {
        guard state == .ready || state == .permissionRequired || state.isError else { return }
        state = .starting
        sessionID &+= 1

        let granted = await speechService.requestPermissions()
        guard granted else {
            state = .permissionRequired
            return
        }

        // Reading the page again plays its cues again; resuming doesn't.
        if resetCues {
            for index in pageCues.indices { pageCues[index].fired = false }
            firedCueCount = 0
        }

        do {
            if pageCues.isEmpty {
                speechService.contextualStrings = TriggerLibrary.contextualStrings(for: language)
            }
            try await speechService.start(language: language)
            // Cloud sounds with keywords play the moment they're read, so
            // have them on disk before the story gets there.
            let keywordCloudSounds = TriggerLibrary.cloudTriggers.map(\.soundID).filter { catalog.info(for: $0) != nil }
            prefetcher?.prefetch(keywordCloudSounds)
            if !speechService.recognitionMode.isEmpty {
                appendLog(text: "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [], note: "speech recognition: " + speechService.recognitionMode)
            }
            if let number = currentPageNumber, let ambience = scene(atPage: number), !ambience.isEmpty {
                applyScene(Set(ambience), sourceText: "")
            }
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    private func stopSession() {
        sessionID &+= 1
        segmentWorkItem?.cancel()
        segmentWorkItem = nil
        keywordSettleWorkItem?.cancel()
        keywordSettleWorkItem = nil
        llmTasks.values.forEach { $0.cancel() }
        llmTasks.removeAll()
        speechService.stop()
        soundPlayer.stopAll()
        eventEngine.reset()
        soundCache.flush()
        cooldowns.removeAll()
        lastPlayedPosition.removeAll()
        lastEntityPosition.removeAll()
        currentScene.removeAll()
        sceneIDs = []
        lastOneShot = nil
        soundStatus = [:]
        noticeWorkItem?.cancel()
        noticeWorkItem = nil
        notice = nil
        state = .ready
        transcript = ""
        recentEffects = []
        heardKeywords = []
        dispatchedLength = 0
        UIApplication.shared.isIdleTimerDisabled = false
    }

    // MARK: - Callbacks

    private func setupCallbacks() {
        speechService.onTranscriptUpdate = { [weak self] newTranscript in
            guard let self else { return }
            let capturedSession = self.sessionID
            Task { @MainActor in
                guard self.sessionID == capturedSession else { return }
                self.onTranscriptUpdated(newTranscript)
            }
        }

        speechService.onNote = { [weak self] note in
            guard let self else { return }
            let capturedSession = self.sessionID
            Task { @MainActor in
                guard self.sessionID == capturedSession else { return }
                self.appendLog(text: "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [], note: "speech: " + note.text)
                if note.kind == .restarting { self.showNotice(.listeningAgain, for: 10) }
            }
        }

        soundPlayer.onDownload = { [weak self] update in
            MainActor.assumeIsolated { self?.handleDownload(update) }
        }

        speechService.onStateChange = { [weak self] newState in
            guard let self else { return }
            let capturedSession = self.sessionID
            Task { @MainActor in
                guard self.sessionID == capturedSession else { return }
                self.state = newState
            }
        }
    }

    private func onTranscriptUpdated(_ newTranscript: String) {
        transcript = newTranscript
        // Words again: recognition is back.
        clearNotice { $0 == .listeningAgain }
        soundPlayer.noteSpeechActivity()

        // Partial results can be revised shorter; never point past the end.
        dispatchedLength = min(dispatchedLength, newTranscript.count)

        runPageCues(newTranscript)
        runKeywordPath(newTranscript, settled: false)
        scheduleKeywordSettle(newTranscript)
        scheduleSegmentAnalysis(newTranscript)
    }

    private func scheduleKeywordSettle(_ text: String) {
        keywordSettleWorkItem?.cancel()
        let capturedSession = sessionID
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == capturedSession, self.transcript == text else { return }
                self.runKeywordPath(text, settled: true)
            }
        }
        keywordSettleWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + keywordSettleDelay, execute: workItem)
    }

    // MARK: - Instant Keyword Path

    /// Runs on every partial result so obvious sounds fire immediately,
    /// without waiting for debounce or the network. The tail of the
    /// transcript is scanned every time, because recognition revises its
    /// last words; an occurrence already heard (same sound, about the same
    /// place) is never played again.
    private func runKeywordPath(_ text: String, settled: Bool) {
        let window = language == .chinese ? 30 : 80
        var start = text.index(text.endIndex, offsetBy: -window, limitedBy: text.startIndex) ?? text.startIndex
        if language != .chinese {
            // Don't start mid-word, or "then" could be scanned as "hen".
            while start > text.startIndex, text[text.index(before: start)].isLetter {
                start = text.index(before: start)
            }
        }
        let offset = text.distance(from: text.startIndex, to: start)
        let tail = String(text[start...])
        // How far an occurrence may shift between partial results (a
        // revised word before it) and still count as the same one.
        let tolerance = language == .chinese ? 4 : 12

        // A scanned page decides when its own sounds play (the wolf howls
        // where the page says, not at every mention of the wolf).
        let pageEntities = Set(pageCues.compactMap { catalog.info(for: $0.soundID)?.entity })

        let analysisStart = currentTime()
        var played: [String] = []
        for match in eventEngine.matches(in: tail, language: language, settled: settled) {
            let end = offset + match.end
            guard !heardKeywords.contains(where: { $0.soundID == match.soundID && abs($0.end - end) <= tolerance }) else { continue }
            heardKeywords.append((match.soundID, end))
            if let entity = catalog.info(for: match.soundID)?.entity, pageEntities.contains(entity) { continue }
            if playSound(match.soundID, sourceText: tail, position: end) {
                played.append(match.soundID)
            }
        }
        if heardKeywords.count > 100 { heardKeywords.removeFirst(heardKeywords.count - 100) }
        guard !played.isEmpty else { return }

        let analysisMs = Int(currentTime().timeIntervalSince(analysisStart) * 1000)
        appendLog(text: tail, method: .keyword, waitMs: 0, analysisMs: analysisMs, soundIDs: played)
    }

    // MARK: - Cache / LLM Path

    private func scheduleSegmentAnalysis(_ text: String) {
        let policy = segmentPolicy(language)
        let newText = text.dropFirst(dispatchedLength)
        let triggerTime = currentTime()

        segmentWorkItem?.cancel()
        segmentWorkItem = nil

        if newText.count >= policy.maxChars
            || (newText.count >= policy.hotWordMinChars && namesCloudSound(newText)) {
            dispatchSegment(text, triggeredAt: triggerTime)
            return
        }
        schedulePauseTier(0, text: text, policy: policy, triggeredAt: triggerTime)
    }

    /// Waits for the next pause tier; sends the text if enough is new by then,
    /// otherwise waits for the next, longer tier.
    private func schedulePauseTier(_ index: Int, text: String, policy: SegmentPolicy, triggeredAt: Date) {
        guard index < policy.pauseTiers.count else { return }
        let tier = policy.pauseTiers[index]
        let previousDelay = index > 0 ? policy.pauseTiers[index - 1].delay : 0
        let capturedSession = sessionID
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == capturedSession else { return }
                if text.count - self.dispatchedLength >= tier.minChars {
                    self.dispatchSegment(text, triggeredAt: triggeredAt)
                } else {
                    self.schedulePauseTier(index + 1, text: text, policy: policy, triggeredAt: triggeredAt)
                }
            }
        }
        segmentWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + (tier.delay - previousDelay), execute: workItem)
    }

    private func namesCloudSound(_ text: Substring) -> Bool {
        let names = catalog.cloudSoundNames()
        guard !names.isEmpty else { return false }
        return text.lowercased()
            .split(whereSeparator: { !$0.isLetter })
            .contains { names.contains(String($0)) }
    }

    /// Hands the not-yet-analyzed tail of the transcript to the cache and the
    /// LLM. Cache hits play instantly; the LLM still runs to follow the scene.
    /// Requests run concurrently and are never cancelled by newer speech, so
    /// continuous reading can't starve them.
    private func dispatchSegment(_ text: String, triggeredAt: Date) {
        guard text.count > dispatchedLength else { return }

        let segmentStart = dispatchedLength
        let segment = String(text.dropFirst(segmentStart))
        dispatchedLength = text.count

        let analysisStart = currentTime()
        let waitMs = Int(analysisStart.timeIntervalSince(triggeredAt) * 1000)
        let segmentLanguage = language
        let context = String(text.prefix(segmentStart).suffix(contextLength))

        let cachedSounds = soundCache.lookup(text: segment, language: segmentLanguage)
        if !cachedSounds.isEmpty {
            let played = cachedSounds.filter {
                playAnalyzedSound($0, segment: segment, segmentStart: segmentStart, position: text.count)
            }
            let analysisMs = Int(currentTime().timeIntervalSince(analysisStart) * 1000)
            appendLog(text: segment, method: .cache, waitMs: waitMs, analysisMs: analysisMs, soundIDs: played)
        }

        let taskID = UUID()
        let capturedSession = sessionID
        let llm = llmService
        llmTasks[taskID] = Task { [weak self] in
            let result: Result<SoundAnalysis, Error>
            do {
                result = .success(try await llm.analyze(text: segment, context: context))
            } catch {
                result = .failure(error)
            }

            guard let self, !Task.isCancelled, self.sessionID == capturedSession else { return }
            self.llmTasks[taskID] = nil
            self.handleLLMResult(
                result, segment: segment, context: context, segmentStart: segmentStart, position: text.count,
                language: segmentLanguage, waitMs: waitMs, analysisStart: analysisStart
            )
        }
    }

    private func handleLLMResult(
        _ result: Result<SoundAnalysis, Error>,
        segment: String, context: String, segmentStart: Int, position: Int,
        language: ReadingLanguage, waitMs: Int, analysisStart: Date
    ) {
        let elapsed = currentTime().timeIntervalSince(analysisStart)
        let analysisMs = Int(elapsed * 1000)

        guard case .success(let analysis) = result else {
            if case .failure(let error) = result {
                appendLog(
                    text: segment, method: .error, waitMs: waitMs, analysisMs: analysisMs,
                    soundIDs: [], note: String(describing: error)
                )
                if let notice = Self.notice(for: error) { showNotice(notice, for: nil) }
            }
            return
        }
        clearNotice { $0 == .offline || $0 == .serviceTrouble }

        // Ignore sounds neither bundled nor in the cloud library (e.g. ones
        // added to the server after this app version's library was fetched).
        let known = analysis.sounds.filter { catalog.info(for: $0.id) != nil }
        let isAmbience = { (id: String) in self.catalog.info(for: id)?.isAmbience ?? false }
        // A one-shot plays where its phrase is read, so its phrase must be in
        // the new text. The model also sees earlier text and sometimes names
        // its sounds again (already played, or deliberately not, when that
        // text was read), or names a sound the text doesn't describe.
        let newText = SoundCache.normalize(segment, language: language)
        let earlierText = SoundCache.normalize(context, language: language)
        // A phrase may also start in the earlier text and end in the new.
        let readText = earlierText + newText
        func endsInNewText(_ trigger: String) -> Bool {
            var searchStart = readText.startIndex
            while let range = readText.range(of: trigger, range: searchStart..<readText.endIndex) {
                if readText.distance(from: readText.startIndex, to: range.upperBound) > earlierText.count { return true }
                searchStart = readText.index(after: range.lowerBound)
            }
            return false
        }
        var oneShots: [LLMSoundMatch] = []
        var fromContext: [String] = []
        var unanchored: [String] = []
        for match in known where !isAmbience(match.id) {
            let trigger = SoundCache.normalize(match.trigger, language: language)
            if trigger.isEmpty || endsInNewText(trigger) {
                oneShots.append(match)
            } else if earlierText.contains(trigger) {
                fromContext.append(match.id)
            } else {
                unanchored.append(match.id + " (“" + match.trigger + "”)")
            }
        }
        let inlineAmbience = known.map(\.id).filter(isAmbience)
        soundCache.store(triggers: oneShots, language: language)

        // Late one-shots would no longer match what is being read.
        let isStale = elapsed > staleResultThreshold
        var played: [String] = []
        var dropped: [String] = []
        for soundID in oneShots.map(\.id) {
            if isStale {
                dropped.append(soundID)
            } else if playAnalyzedSound(soundID, segment: segment, segmentStart: segmentStart, position: position) {
                played.append(soundID)
            }
        }

        // Ambience follows the scene, so it's applied even when late.
        var notes: [String] = []
        let playedTriggers = oneShots.filter { played.contains($0.id) }.map { $0.id + " ← “" + $0.trigger + "”" }
        if !playedTriggers.isEmpty {
            notes.append(playedTriggers.joined(separator: ", "))
        }
        if let sceneAmbience = analysis.ambience {
            let scene = Set(sceneAmbience.filter(isAmbience) + inlineAmbience)
            applyScene(scene, sourceText: segment)
            notes.append("scene: " + (scene.isEmpty ? "quiet" : scene.sorted().joined(separator: ", ")))
        } else {
            played += inlineAmbience.filter { playSound($0, sourceText: segment, position: position) }
        }
        if !dropped.isEmpty {
            notes.append("late, skipped: " + dropped.joined(separator: ", "))
        }
        if !fromContext.isEmpty {
            notes.append("earlier text, skipped: " + fromContext.joined(separator: ", "))
        }
        if !unanchored.isEmpty {
            notes.append("not in the new text, skipped: " + unanchored.joined(separator: ", "))
        }
        if !analysis.missing.isEmpty {
            notes.append("no sound yet: " + analysis.missing.map { "“" + $0 + "”" }.joined(separator: ", "))
        }
        // Only when this stretch stayed silent: the model also reports gaps
        // next to sounds that do fit ("it rained" while the rain plays).
        let stayedSilent = played.isEmpty && analysis.ambience == nil && inlineAmbience.isEmpty
            && !lastPlayedPosition.values.contains { $0 > segmentStart }
        if let phrase = analysis.missing.first, stayedSilent {
            // Name the words only if they were really read.
            let normalized = SoundCache.normalize(phrase, language: language)
            let read = !normalized.isEmpty && newText.contains(normalized)
            showNotice(.noSoundYet(phrase: read ? phrase : ""), for: 6)
        }

        // Download what the story is heading towards, so it plays instantly.
        let queued = prefetcher?.prefetch(analysis.upcoming.filter { catalog.info(for: $0) != nil }) ?? []
        if !queued.isEmpty {
            notes.append("prefetch: " + queued.joined(separator: ", "))
        }

        let foundAnything = !analysis.sounds.isEmpty || analysis.ambience != nil
        appendLog(
            text: segment, method: foundAnything ? .llm : .noMatch,
            waitMs: waitMs, analysisMs: analysisMs, soundIDs: played,
            note: notes.isEmpty ? nil : notes.joined(separator: " · ")
        )
    }

    private func applyScene(_ soundIDs: Set<String>, sourceText: String) {
        let events = soundIDs.sorted().compactMap { makeEvent($0, sourceText: sourceText) }
        for soundID in currentScene where !soundIDs.contains(soundID) { soundStatus[soundID] = nil }
        // The player reports, during the call, the ones it has to download.
        for event in events where soundStatus[event.soundID] != .downloading { soundStatus[event.soundID] = nil }
        soundPlayer.setAmbience(events)
        for event in events where !currentScene.contains(event.soundID) {
            addRecentEffect(event)
        }
        currentScene = soundIDs
        sceneIDs = soundIDs.sorted()
    }

    /// Plays a sound found by cache/LLM unless the keyword path already
    /// played it, or another sound of the same thing (a wolf's howl, then
    /// its growl), for this stretch of text.
    private func playAnalyzedSound(_ soundID: String, segment: String, segmentStart: Int, position: Int) -> Bool {
        if let lastPosition = lastPlayedPosition[soundID], lastPosition > segmentStart {
            return false
        }
        if let entity = catalog.info(for: soundID)?.entity,
           let lastPosition = lastEntityPosition[entity], lastPosition > segmentStart {
            return false
        }
        return playSound(soundID, sourceText: segment, position: position)
    }

    // MARK: - Playback

    @discardableResult
    private func playSound(_ soundID: String, sourceText: String, position: Int) -> Bool {
        let now = currentTime()
        if let lastFired = cooldowns[soundID], now.timeIntervalSince(lastFired) < cooldownInterval {
            return false
        }
        guard let event = makeEvent(soundID, sourceText: sourceText) else { return false }

        // The player reports, during the call, if it has to download it first.
        if soundStatus[soundID] != .downloading { soundStatus[soundID] = nil }
        soundPlayer.play(event: event)
        addRecentEffect(event)
        if catalog.info(for: soundID)?.isAmbience == true {
            // A background sound started by a keyword is part of the scene too.
            if currentScene.insert(soundID).inserted { sceneIDs = currentScene.sorted() }
        } else {
            lastOneShot = event
        }
        cooldowns[soundID] = now
        lastPlayedPosition[soundID] = position
        if let entity = catalog.info(for: soundID)?.entity { lastEntityPosition[entity] = position }
        return true
    }

    private func handleDownload(_ update: SoundDownload) {
        let soundID = update.soundID
        let phase: String
        switch update.phase {
        case .started:
            soundStatus[soundID] = .downloading
            showNotice(.downloading(soundID: soundID), for: 20)
            phase = "downloading"
        case .played:
            soundStatus[soundID] = nil
            clearNotice { $0 == .downloading(soundID: soundID) }
            phase = "arrived, playing"
        case .tooLate:
            soundStatus[soundID] = .nextTime
            showNotice(.downloadedLate(soundID: soundID), for: 6)
            phase = "arrived too late, plays next time"
        case .failed:
            soundStatus[soundID] = .failed
            showNotice(.downloadFailed(soundID: soundID), for: 8)
            phase = "failed"
        case .notNeeded:
            soundStatus[soundID] = nil
            clearNotice { $0 == .downloading(soundID: soundID) }
            phase = "arrived after the scene changed"
        }
        appendLog(text: "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [], note: "download: \(soundID) \(phase)")
    }

    // MARK: - Notices

    /// Shows a notice for `duration` seconds, or until cleared when nil.
    private func showNotice(_ newNotice: ReadingNotice, for duration: TimeInterval?) {
        if let notice, notice != newNotice, notice.priority > newNotice.priority { return }
        notice = newNotice
        noticeWorkItem?.cancel()
        noticeWorkItem = nil
        guard let duration else { return }
        let workItem = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.notice == newNotice else { return }
                self.notice = nil
            }
        }
        noticeWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    private func clearNotice(where matches: (ReadingNotice) -> Bool) {
        guard let notice, matches(notice) else { return }
        self.notice = nil
        noticeWorkItem?.cancel()
        noticeWorkItem = nil
    }

    private static func notice(for error: Error) -> ReadingNotice? {
        if error is CancellationError { return nil }
        if let backendError = error as? BackendError, case .notConfigured = backendError { return nil }
        if error is URLError { return .offline }
        return .serviceTrouble
    }

    private func makeEvent(_ soundID: String, sourceText: String) -> StoryEvent? {
        guard let info = catalog.info(for: soundID) else { return nil }
        return StoryEvent(
            id: UUID(),
            type: info.type,
            entity: info.entity,
            soundID: soundID,
            intensity: info.intensity,
            delayMilliseconds: 0,
            cooldownSeconds: cooldownInterval,
            sourceText: sourceText
        )
    }

    private func appendLog(
        text: String, method: AnalysisLog.Method, waitMs: Int, analysisMs: Int,
        soundIDs: [String], note: String? = nil
    ) {
        let log = AnalysisLog(
            timestamp: currentTime(),
            inputText: text,
            method: method,
            waitMs: waitMs,
            analysisMs: analysisMs,
            soundIDs: soundIDs,
            note: note
        )
        analysisLogs.insert(log, at: 0)
        if analysisLogs.count > 50 {
            analysisLogs = Array(analysisLogs.prefix(50))
        }
    }

    private func addRecentEffect(_ event: StoryEvent) {
        story?.soundCount += 1
        if story?.soundIDs.contains(event.soundID) == false {
            story?.soundIDs.append(event.soundID)
        }
        recentEffects.insert(event, at: 0)
        if recentEffects.count > 3 {
            recentEffects = Array(recentEffects.prefix(3))
        }
    }
}

private extension ListeningState {
    var isError: Bool {
        if case .error = self { return true }
        return false
    }
}
