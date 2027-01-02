import AVFoundation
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
        switch language.isCharacterBased {
        case true:
            // Chinese recognition has no punctuation and no spaces, and
            // sound names are English, so pauses and length decide.
            return SegmentPolicy(maxChars: 20, hotWordMinChars: .max, pauseTiers: [(0.6, 10), (1.2, 4), (2.5, 1)])
        default:
            return SegmentPolicy(maxChars: 60, hotWordMinChars: 12, pauseTiers: [(0.6, 30), (1.2, 12), (2.5, 1)])
        }
    }
}

/// How the book being read is known.
enum ReadingMode: String, Codable, Equatable {
    /// Every page photographed (or from a shared plan): sounds line by line.
    case wholeBook
    /// Only the cover: sounds guessed from it.
    case cover
    /// Nothing photographed: keywords and live analysis only.
    case noBook
}

/// One story, from the first page to "The end".
struct StoryProgress: Equatable {
    var startedAt: Date
    /// How the book was known when reading started.
    var mode: ReadingMode = .noBook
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
    /// This phone's AI allowance for today is used up: keywords only until tomorrow.
    case dailyLimit
    /// The free plan's live analysis without a book is used up for today
    /// (`perDay` readings): keywords only for this reading.
    case freeLimit(perDay: Int?)
    /// This month's AI for the subscription (shared with the family) is
    /// used up: keywords only until `until`.
    case planLimit(until: Date?)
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
        case .offline, .serviceTrouble, .dailyLimit, .freeLimit, .planLimit: return 3
        case .listeningAgain: return 2
        case .downloading, .downloadedLate, .downloadFailed: return 1
        case .noSoundYet: return 0
        }
    }
}

private struct PageCue {
    /// The page it's on: the open page, or the next one.
    let page: Int
    let soundID: String
    /// Normalized phrases, any of which fires the cue: the whole trigger and,
    /// for long ones, its end, in case recognition garbles the start.
    let patterns: [String]
    /// The words on the page, when known.
    var trigger: String?
    /// For a book known only from a shared plan: the phrase's hash and
    /// length in words, matched against windows of what's heard.
    var hashed: HashedPhrase?
    var fired = false
}

private struct HashedPhrase: Equatable {
    let hash: UInt32
    let length: Int
}

/// Where photographing only the cover has got.
enum CoverState: Equatable {
    /// Reading the cover, looking the book up.
    case working
    /// Nobody has shared this book yet: sounds guessed from its cover.
    case prediction(title: String, sounds: [String], ambience: [String])
    /// Nothing could be worked out (no server, nothing readable).
    case failed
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
    /// What's being read hasn't matched a page for a while.
    @Published private(set) var isPageLost = false
    /// The page just turned to by following the reading, shown briefly.
    @Published private(set) var autoTurnedTo: Int?
    /// Books photographed before, most recently read first.
    @Published private(set) var shelf: [StoredBook] = []
    /// The open book's place on the shelf.
    @Published private(set) var openBookID: UUID? {
        didSet { bookPreparer.scanID = openBookID?.uuidString }
    }
    /// The open book's ISBN, from its barcode.
    @Published private(set) var bookISBN: String?
    /// Photographing only the cover, when that's what was done.
    @Published private(set) var coverState: CoverState?
    /// Words read from the cover, for the shelf.
    private var coverTitle: String?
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
    /// The latest one-shot that played and what set it off, for "that's wrong".
    @Published private(set) var lastPlayed: PlayedSound?
    /// The reading just finished, for the recap.
    @Published private(set) var lastRecord: ReadingRecord?

    var currentTime: () -> Date = { Date() }
    /// Whether page pictures are sent for analysis (Settings).
    var analyzesPictures: Bool {
        get { UserDefaults.standard.object(forKey: Self.analyzePicturesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: Self.analyzePicturesKey) }
    }
    static let analyzePicturesKey = "analyzePictures"
    var segmentPolicy: (ReadingLanguage) -> SegmentPolicy = SegmentPolicy.standard
    /// Remembers a picked language and switches the app to it (`forLaunch`).
    /// Opening a book in another language doesn't: nobody picked that.
    var onLanguagePicked: (ReadingLanguage) -> Void = { _ in }

    private let speechService: SpeechRecognizing
    private let eventEngine: StoryEventEngine
    private let soundPlayer: SoundEffectPlaying
    private let llmService: SoundMatching
    private let soundCache: SoundCache
    /// Gives the audio back to other apps once nothing is listening or
    /// playing (replaced in tests).
    var releaseAudio: () -> Void = {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    private let catalog: SoundCatalogProviding
    private let prefetcher: SoundPrefetching?
    private let pageAnalyzer: PageAnalyzing?
    private let bookPreparer: BookPreparer
    private let textRecognizer: PageTextRecognizing
    private let bookStore: BookStore?
    private let recordStore: ReadingRecordStore?
    /// The reading in progress, put together as it goes.
    private var record: ReadingRecord?
    /// Sounds marked wrong in the open book (saved with it), or, without a
    /// book, in this reading only.
    private var feedback: [SoundFeedback] = []
    private var bookCreatedAt: Date?
    private var savedPages: [BookPage] = []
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
    /// Until when the server said this phone's AI allowance is used up: the
    /// next day (the phone's own), or the next month (the subscription's).
    private var aiPausedUntil: Date?
    /// The free plan's live analysis ran out in this reading (without a book).
    private struct FreeLimit { let reading: UUID? }
    private var freeLimit: FreeLimit?
    /// The open book is analyzed from its words only (its pictures aren't
    /// sent): chosen when this month's free scans are used up.
    private(set) var wordsOnlyBook = false

    /// When the AI is back after this error, or nil if it isn't a limit of the day or month.
    private func aiPause(after error: Error) -> Date? {
        switch error as? BackendError {
        case .dailyLimit:
            return Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: currentTime()))
        case .planLimit(let until):
            if let until { return until }
            let calendar = Calendar.current
            let month = calendar.dateInterval(of: .month, for: currentTime())
            return month?.end
        default:
            return nil
        }
    }
    /// Transcript position at which each sound last played, so a late LLM
    /// result doesn't replay a sound the keyword path already covered.
    private var lastPlayedPosition: [String: Int] = [:]
    /// The same, by what makes the sound ("wolf"), across its sounds.
    private var lastEntityPosition: [String: Int] = [:]
    /// Ambience beds playing for the scene.
    private var currentScene: Set<String> = []
    /// Background sounds whose time was up, and when: they rest before they
    /// may come back (`AmbienceTime.rest`).
    private var ambienceEndedAt: [String: Date] = [:]
    /// The scene live analysis last named. It names it again for every
    /// stretch of the story, which isn't a reason to play it again.
    private var liveScene: Set<String> = []

    private var pageCues: [PageCue] = []
    /// Follows the reading from page to page.
    private var tracker: PageTracker?
    private var pageFollowPauseItem: DispatchWorkItem?
    private var autoTurnNoticeItem: DispatchWorkItem?
    /// Quiet this long at the end of a page before a page of pictures only
    /// counts as reached.
    var picturePagePause: TimeInterval = 4
    /// The page cues were armed from, to re-arm when it changes (finished
    /// preparing, or retaken).
    private var armedPage: BookPage?
    private var armedNext: BookPage?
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
        textRecognizer: PageTextRecognizing = VisionTextRecognizer(),
        bookStore: BookStore? = .shared,
        barcodeReader: BarcodeReading = VisionBarcodeReader(),
        recordStore: ReadingRecordStore? = .shared
    ) {
        self.bookStore = bookStore
        self.recordStore = recordStore
        self.speechService = speechService
        self.eventEngine = eventEngine
        self.soundPlayer = soundPlayer
        self.llmService = llmService
        self.soundCache = soundCache
        self.catalog = catalog
        self.prefetcher = prefetcher
        self.pageAnalyzer = pageAnalyzer
        self.textRecognizer = textRecognizer
        self.bookPreparer = BookPreparer(
            textRecognizer: textRecognizer, pageAnalyzer: pageAnalyzer, catalog: catalog, barcodeReader: barcodeReader
        )
        setupCallbacks()
        setupBookCallbacks()
        shelf = bookStore?.all() ?? []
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
        onLanguagePicked(newLanguage)
        language = newLanguage
        if wasListening {
            Task { await startSession() }
        }
    }

    /// The app's own text in a language of its own, or (nil) in the reading language's.
    func fixAppLanguage(_ localization: String?) {
        objectWillChange.send()
        AppLanguage.fix(localization, reading: language)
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

    /// How the open book is known: every page, its cover, or not at all.
    var readingMode: ReadingMode {
        if !bookPages.isEmpty { return .wholeBook }
        return isReadingGuessedSounds ? .cover : .noBook
    }

    /// Starts reading the current page from its beginning.
    func startReading() {
        beginStory()
        story?.mode = readingMode
        if record == nil {
            let book = openBookID.flatMap { bookStore?.book($0) }
            record = ReadingRecord(
                id: UUID(), bookID: book?.id, bookTitle: book?.title ?? coverTitle, mode: readingMode, language: language,
                startedAt: currentTime(), pageCount: bookPages.count
            )
            lastRecord = nil
        }
        if let record { (llmService as? ReadingTagging)?.tagReading(id: record.id, mode: readingMode) }
        markBookRead()
        isPaused = false
        Task { await startSession(resetCues: true) }
    }

    /// Recognition failed, or the microphone or speech recognition wasn't
    /// allowed: the reading can only go on by trying again.
    var needsRetry: Bool { state.isError || state == .permissionRequired }

    /// Tries listening again after an error or once permission is given,
    /// keeping the story and which cues already played.
    func retryListening() {
        guard needsRetry else { return }
        isPaused = false
        Task { await startSession(resetCues: false) }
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
        if var record {
            record.endedAt = currentTime()
            record.pageCount = bookPages.count
            // A new book goes on the shelf once its pages are prepared, often
            // while it's read for the first time: the reading is still its.
            if record.bookID == nil, let id = openBookID, let book = bookStore?.book(id) {
                record.bookID = id
                record.bookTitle = record.bookTitle ?? book.title
            }
            recordStore?.save(record, now: currentTime())
            lastRecord = record
            self.record = nil
        }
    }

    /// Back to a blank slate for the next story.
    func resetStory() {
        if isStartingOrListening { stopSession() }
        isPaused = false
        story = nil
        record = nil
        lastRecord = nil
        closeBook()
    }

    /// The parent's rating of the reading just finished (1–5).
    func rate(_ stars: Int) {
        guard var record = lastRecord else { return }
        record.rating = min(max(stars, 1), 5)
        recordStore?.save(record, now: currentTime())
        lastRecord = record
    }

    /// Seconds into the reading, for the record.
    private var readingTime: TimeInterval {
        record.map { currentTime().timeIntervalSince($0.startedAt) } ?? 0
    }

    // MARK: - "That's wrong"

    /// Marks a sound wrong where it played: another sound plays there from
    /// now on (and once now, to hear it), or none. Kept with the book on
    /// this phone; without a book, for this reading only.
    func markWrong(_ sound: PlayedSound, replacement: String?) {
        let rule = SoundFeedback(page: sound.page, soundID: sound.soundID, replacement: replacement, trigger: sound.trigger, at: currentTime())
        feedback.removeAll { $0.soundID == rule.soundID && $0.page == rule.page }
        feedback.append(rule)
        let time = readingTime
        record?.wrong.append(.init(at: time, page: sound.page, soundID: sound.soundID, trigger: sound.trigger, replacement: replacement))
        if let id = openBookID, var book = bookStore?.book(id) {
            book.feedback = feedback
            bookStore?.save(book)
            shelf = bookStore?.all() ?? shelf
        }
        appendLog(text: sound.trigger ?? "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [],
                  note: "marked wrong: \(sound.soundID) → \(replacement ?? "no sound") on page \(sound.page.map(String.init) ?? "-")")
        if let replacement, isListening {
            cooldowns[replacement] = nil
            playSound(replacement, sourceText: sound.trigger ?? "", position: transcript.count, source: .replacement, trigger: sound.trigger)
        } else if lastPlayed?.id == sound.id {
            lastPlayed = nil
        }
    }

    /// Sounds that might fit where `sound` played: those the words name,
    /// other sounds of the same thing, the book's own sounds of the same
    /// kind, then others of the same kind.
    func alternatives(to sound: PlayedSound, limit: Int = 4) -> [String] {
        guard let info = catalog.info(for: sound.soundID) else { return [] }
        var seen: Set<String> = [sound.soundID]
        var result: [String] = []
        func add(_ ids: [String]) {
            for id in ids where result.count < limit {
                guard let other = catalog.info(for: id), !other.isAmbience, seen.insert(id).inserted else { continue }
                result.append(id)
            }
        }
        if let trigger = sound.trigger {
            add(eventEngine.matches(in: trigger, language: language).map(\.soundID))
        }
        let all = catalog.allSoundIDs()
        add(all.filter { catalog.info(for: $0)?.entity == info.entity })
        let bookSounds = (bookPreparer.overview?.sounds ?? []) + bookPages.flatMap(\.soundIDs)
        add(bookSounds.filter { catalog.info(for: $0)?.type == info.type })
        add(all.filter { catalog.info(for: $0)?.type == info.type })
        return result
    }

    /// The readings kept on this phone, newest first.
    var readingRecords: [ReadingRecord] { recordStore?.all() ?? [] }

    func deleteReadingRecords() {
        objectWillChange.send()
        recordStore?.removeAll()
        // The phrases heard while reading that it remembered go too.
        soundCache.reset()
    }

    /// Sounds marked wrong in this reading.
    var markedWrong: [ReadingRecord.Wrong] { (record ?? lastRecord)?.wrong ?? [] }

    // MARK: - Book

    var canScanPages: Bool { pageAnalyzer != nil }

    /// The page being read.
    var page: BookPage? {
        guard let number = currentPageNumber, bookPages.indices.contains(number - 1) else { return nil }
        return bookPages[number - 1]
    }

    /// Starts a new book from its photos, one page each, and opens page 1.
    /// A book known only by its cover becomes this book: the photos win.
    func prepareBook(_ images: [UIImage], wordsOnly: Bool = false) async {
        let coverOnly = openBookID.flatMap { bookStore?.book($0) }.flatMap { $0.isCoverOnly ? $0 : nil }
        closeBook()
        wordsOnlyBook = wordsOnly
        // What was marked wrong on the cover-only book still holds for the
        // whole book.
        feedback = coverOnly?.feedback ?? []
        beginStory()
        let id = coverOnly?.id ?? UUID()
        openBookID = id
        bookCreatedAt = coverOnly?.createdAt ?? currentTime()
        coverTitle = coverOnly?.title
        if let cover = images.first, let bookStore {
            Task.detached(priority: .utility) {
                if let jpeg = BookStore.coverThumbnail(from: cover) { bookStore.saveCover(jpeg, for: id) }
            }
        }
        let generation = bookGeneration
        let pagePhotos = await bookPreparer.separateBarcodes(images)
        guard generation == bookGeneration else { return }
        bookISBN = bookPreparer.isbn
        let work = bookPreparer.append(pagePhotos)
        tracker = PageTracker(book: bookPages, language: language)
        showPage(1)
        await bookPreparer.prepare(work, language: language)
    }

    /// Photos of further pages, added to the end of the book.
    func addPages(_ images: [UIImage]) async {
        let pagePhotos = await bookPreparer.separateBarcodes(images)
        bookISBN = bookPreparer.isbn
        await bookPreparer.add(pagePhotos, language: language)
    }

    /// A new photo of one page.
    func retakePage(_ number: Int, with image: UIImage) async {
        await bookPreparer.replace(page: number, with: image, language: language)
    }

    /// Asks the server again for a page whose analysis failed.
    func retryPage(_ number: Int) async {
        await bookPreparer.retry(page: number, language: language)
    }

    /// Opens a page the reader picked (turned by hand); following the
    /// reading carries on from there.
    func showPage(_ number: Int) {
        guard bookPages.indices.contains(number - 1) else { return }
        if record != nil, number != currentPageNumber {
            let time = readingTime
            record?.pageEvents.append(.init(at: time, page: number, kind: .byHand))
        }
        tracker?.move(to: number)
        isPageLost = false
        openPage(number)
    }

    /// Opens a page: its cues are armed, and its scene starts if reading.
    private func openPage(_ number: Int) {
        guard bookPages.indices.contains(number - 1) else { return }
        let turnedBack = currentPageNumber.map { number < $0 } ?? false
        currentPageNumber = number
        if openedPages.insert(number).inserted, story != nil {
            story?.pages = openedPages.count
        }
        armCurrentPage()
        // Turning forward lets the background sound play out unless the page
        // sets its own; going back leaves it behind.
        let scene = page?.ambience ?? (turnedBack ? [] : nil)
        if isListening, let scene {
            applyScene(Set(scene), sourceText: "", seconds: page?.ambienceSeconds)
        }
        // A page of pictures only may have a sound for turning to it.
        if isListening, let arrival = page?.arrival, !(page?.hasWords ?? true) {
            if playSound(arrival, sourceText: "", position: transcript.count, source: .arrival) {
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

    // MARK: - Cover only

    /// Only the cover (and the barcode on the back) was photographed. If
    /// another family shared this book, it's ready to read just as if every
    /// page had been photographed; otherwise its sounds are guessed from the
    /// cover and downloaded, and reading relies on keywords and live analysis.
    @discardableResult
    func prepareFromCover(_ images: [UIImage]) async -> Bool {
        closeBook()
        beginStory()
        coverState = .working
        let generation = bookGeneration
        // False once the reader went back or opened another book meanwhile.
        var current: Bool { generation == bookGeneration }
        let photos = await bookPreparer.separateBarcodes(images)
        guard current else { return false }
        let isbn = bookPreparer.isbn
        bookISBN = isbn
        let cover = photos.first
        var words: String?
        if let cover, let text = try? await textRecognizer.recognizeText(in: cover, language: language),
           !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            words = text
        }
        guard current else { return false }
        let title = words.flatMap { text in
            StoredBook.title(from: [BookPage(number: 1, text: text)], language: language, date: currentTime())
        }
        // Already on the shelf (same barcode): open it, no AI needed.
        if let isbn, let onShelf = shelf.first(where: { $0.isbn == isbn && $0.language == language }) {
            openStoredBook(onShelf.id)
            appendLog(text: "", method: .page, waitMs: 0, analysisMs: 0, soundIDs: [], note: "cover: \(isbn) is on the shelf")
            return true
        }
        guard let pageAnalyzer else {
            coverState = .failed
            return true
        }
        let shared = isbn == nil ? nil : try? await pageAnalyzer.sharedPlan(isbn: isbn!, language: language)
        guard current else { return false }
        if let isbn, let plan = shared, !plan.pages.isEmpty {
            let id = UUID()
            openBookID = id
            bookCreatedAt = currentTime()
            coverTitle = title
            if let cover, let bookStore {
                Task.detached(priority: .utility) {
                    if let jpeg = BookStore.coverThumbnail(from: cover) { bookStore.saveCover(jpeg, for: id) }
                }
            }
            bookPreparer.loadShared(plan, language: language)
            coverState = nil
            tracker = PageTracker(book: bookPages, language: language)
            showPage(1)
            prefetcher?.prefetch((bookPreparer.overview?.sounds ?? []) + bookPages.flatMap(\.soundIDs))
            appendLog(text: "", method: .page, waitMs: 0, analysisMs: 0, soundIDs: [], note: "cover: shared plan for \(isbn), \(plan.pages.count) pages")
            return true
        }
        var picture: Data?
        if analyzesPictures, let cover { picture = await PagePicture.jpeg(from: cover) }
        do {
            let guess = try await pageAnalyzer.predictFromCover(title: words ?? "", picture: picture, language: language)
            guard current else { return false }
            let sounds = guess.sounds.filter { catalog.info(for: $0) != nil }
            let ambience = guess.ambience.filter { catalog.info(for: $0)?.isAmbience == true }
            coverState = .prediction(title: title ?? "", sounds: sounds, ambience: ambience)
            prefetcher?.prefetch(ambience + sounds)
            shelveCoverOnly(cover: cover, title: title, isbn: isbn, guess: CoverGuess(sounds: sounds, ambience: ambience))
            appendLog(text: words ?? "", method: .page, waitMs: 0, analysisMs: 0, soundIDs: sounds, note: "cover: guessed \(sounds.count) sounds")
        } catch {
            guard current else { return false }
            coverState = .failed
            appendLog(text: "", method: .error, waitMs: 0, analysisMs: 0, soundIDs: [], note: "cover: \(error)")
        }
        return true
    }

    /// Puts a book known only by its cover on the shelf, with its guessed
    /// sounds, so reading it again needs no photos and no AI.
    private func shelveCoverOnly(cover: UIImage?, title: String?, isbn: String?, guess: CoverGuess) {
        guard let bookStore else { return }
        let id = UUID()
        let now = currentTime()
        openBookID = id
        bookCreatedAt = now
        if let cover {
            Task.detached(priority: .utility) {
                if let jpeg = BookStore.coverThumbnail(from: cover) { bookStore.saveCover(jpeg, for: id) }
            }
        }
        let book = StoredBook(
            id: id, title: title ?? StoredBook.title(from: [], language: language, date: now), language: language,
            createdAt: now, pages: [], isbn: isbn, coverGuess: guess
        )
        bookStore.save(book)
        shelf = bookStore.all()
    }

    /// Reading a book known only by its cover, with guessed sounds.
    var isReadingGuessedSounds: Bool {
        if case .prediction = coverState { return true }
        return false
    }

    /// The guessed setting, while reading a book known only by its cover.
    private var predictedScene: [String]? {
        if case .prediction(_, _, let ambience) = coverState, !ambience.isEmpty { return ambience }
        return nil
    }

    // MARK: - Bookshelf

    /// Opens a book from the shelf: its pages and sounds are ready, with no
    /// photos and no AI.
    func openStoredBook(_ id: UUID) {
        guard let book = bookStore?.book(id) else { return }
        if isStartingOrListening { stopSession() }
        closeBook()
        language = book.language
        beginStory()
        openBookID = id
        bookCreatedAt = book.createdAt
        feedback = book.feedback ?? []
        if book.isCoverOnly, let guess = book.coverGuess {
            bookISBN = book.isbn
            coverTitle = book.title
            coverState = .prediction(title: book.title, sounds: guess.sounds, ambience: guess.ambience)
            prefetcher?.prefetch(guess.ambience + guess.sounds)
            return
        }
        bookPreparer.load(pages: book.pages, overview: book.overview, isbn: book.isbn)
        bookISBN = book.isbn
        savedPages = bookPages
        tracker = PageTracker(book: bookPages, language: language)
        showPage(1)
        prefetcher?.prefetch((book.overview?.sounds ?? []) + bookPages.flatMap(\.soundIDs))
    }

    /// The shelf again, after a book changed elsewhere (an improved plan).
    /// The open book is reopened with it unless it's being read.
    func reloadShelf(reopening id: UUID? = nil) {
        shelf = bookStore?.all() ?? []
        if let id, openBookID == id, record == nil, !isStartingOrListening { openStoredBook(id) }
    }

    func renameBook(_ id: UUID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var book = bookStore?.book(id), !trimmed.isEmpty else { return }
        book.title = String(trimmed.prefix(60))
        book.titleIsCustom = true
        bookStore?.save(book)
        shelf = bookStore?.all() ?? []
    }

    func deleteBook(_ id: UUID) {
        bookStore?.delete(id)
        recordStore?.deleteAll(of: id)
        if openBookID == id { openBookID = nil }
        shelf = bookStore?.all() ?? []
    }

    func coverImage(for id: UUID) -> UIImage? {
        bookStore?.cover(for: id)
    }

    /// Books changed outside the reading flow (restored from the cloud shelf).
    func reloadShelf() {
        shelf = bookStore?.all() ?? []
    }

    /// Puts the open book on the shelf once every page is prepared, and
    /// again after a page is retaken or added.
    private func saveBookIfPrepared() {
        guard let id = openBookID, let bookStore, !bookPages.isEmpty, bookPages.allSatisfy(\.isSettled),
              bookPages.contains(where: { $0.status == .ready }), bookPages != savedPages else { return }
        var book = bookStore.book(id) ?? StoredBook(
            id: id, title: "", language: language, createdAt: bookCreatedAt ?? currentTime(), pages: []
        )
        book.pages = bookPages
        book.overview = bookPreparer.overview
        book.isbn = bookPreparer.isbn ?? book.isbn
        book.coverGuess = nil
        if !feedback.isEmpty { book.feedback = feedback }
        book.language = language
        if !book.titleIsCustom {
            book.title = coverTitle ?? StoredBook.title(from: bookPages, language: language, date: book.createdAt)
        }
        bookStore.save(book)
        savedPages = bookPages
        shelf = bookStore.all()
    }

    private func markBookRead() {
        guard let id = openBookID else { return }
        bookStore?.markRead(id, at: currentTime())
        shelf = bookStore?.all() ?? []
    }

    /// Changes whenever the open book does, so a slow cover lookup or barcode
    /// scan that finishes after the reader went back, or opened another book,
    /// doesn't take over the screen.
    private(set) var bookGeneration = 0

    func closeBook() {
        bookGeneration &+= 1
        bookPreparer.reset()
        openBookID = nil
        bookISBN = nil
        coverState = nil
        coverTitle = nil
        bookCreatedAt = nil
        savedPages = []
        bookDownloads = nil
        tracker = nil
        isPageLost = false
        autoTurnedTo = nil
        pageFollowPauseItem?.cancel()
        currentPageNumber = nil
        openedPages = []
        pageCues = []
        armedPage = nil
        firedCueCount = 0
        feedback = []
        wordsOnlyBook = false
        speechService.contextualStrings = TriggerLibrary.contextualStrings(for: language)
    }

    private func setupBookCallbacks() {
        bookPreparer.currentTime = { [unowned self] in self.currentTime() }
        bookPreparer.analyzesPictures = { [unowned self] in self.analyzesPictures && !self.wordsOnlyBook }
        bookPreparer.onChange = { [weak self] pages in
            guard let self else { return }
            self.bookPages = pages
            self.tracker?.update(book: pages)
            self.isUnderstandingBook = self.bookPreparer.isUnderstandingBook
            self.updateBookDownloads()
            self.saveBookIfPrepared()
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

    /// Arms the open page's cues from the start of the page, and the next
    /// page's too, so reading straight on plays them (and turns the page).
    private func armCurrentPage(startingScene: Bool = false) {
        let page = page
        let next = page.flatMap { bookPages.indices.contains($0.number) ? bookPages[$0.number] : nil }
        let wasArmed = armedPage?.number == page?.number && armedPage?.cues == page?.cues
            && armedNext?.number == next?.number && armedNext?.cues == next?.cues
        let sceneIsNew = armedPage?.number != page?.number || armedPage?.isSettled != true || armedPage?.ambience != page?.ambience
        armedPage = page
        armedNext = next
        // Help recognition with the book's own words: its names and made-up
        // words, then this page's and the next one's (used from the next
        // start of recognition). Their text may have just been read.
        speechService.contextualStrings = RecognitionHints.hints(
            open: page, next: next, distinctive: distinctiveWords(), language: language
        )
        // A page that finished preparing while open starts its scene now,
        // also one with a background and no cues.
        if startingScene, sceneIsNew, isListening, let page, page.isSettled, let ambience = page.ambience, !ambience.isEmpty {
            applyScene(Set(ambience), sourceText: "", seconds: page.ambienceSeconds)
        }
        guard !wasArmed else { return }
        let previous = pageCues
        pageCues = [page, next].compactMap { $0 }.flatMap { page in
            page.cues.compactMap { Self.makeCue($0, page: page.number, language: language) }
        }
        // Cues of a page already played as the next one stay played.
        for index in pageCues.indices {
            let cue = pageCues[index]
            if previous.contains(where: {
                $0.fired && $0.page == cue.page && $0.soundID == cue.soundID && $0.patterns == cue.patterns && $0.hashed == cue.hashed
            }) {
                pageCues[index].fired = true
            }
        }
        updateFiredCount()
    }

    /// The book's names and made-up words, worked out once per book text.
    private var distinctiveCache: (key: Int, words: [String])?

    private func distinctiveWords() -> [String] {
        let texts = bookPages.map(\.text)
        var hasher = Hasher()
        hasher.combine(texts)
        hasher.combine(language)
        let key = hasher.finalize()
        if let distinctiveCache, distinctiveCache.key == key { return distinctiveCache.words }
        let words = RecognitionHints.distinctiveWords(in: texts, language: language)
        distinctiveCache = (key, words)
        return words
    }

    /// Analyze the first pages before the overview is back (off only to
    /// measure the difference).
    var startsPagesBeforeOverview: Bool {
        get { bookPreparer.startsEarlyPages }
        set { bookPreparer.startsEarlyPages = newValue }
    }

    private func updateFiredCount() {
        firedCueCount = pageCues.filter { $0.fired && $0.page == currentPageNumber }.count
    }

    // MARK: - Following the reading

    /// Moves to the page being read, if the words say it changed.
    private func followPages(_ text: String) {
        guard var tracker, currentPageNumber != nil else { return }
        let event = tracker.observe(text)
        self.tracker = tracker
        handle(event)
        schedulePicturePageCheck()
    }

    private func handle(_ event: PageTracker.Event?) {
        guard let event else { return }
        switch event {
        case .turned(let number):
            turnFollowingTheReading(to: number)
        case .lost:
            isPageLost = true
            let time = readingTime
            if let page = currentPageNumber { record?.pageEvents.append(.init(at: time, page: page, kind: .lost)) }
            appendLog(text: "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [], note: "page follow: lost on page \(currentPageNumber ?? 0)")
        case .found(let number):
            isPageLost = false
            if number != currentPageNumber { turnFollowingTheReading(to: number) }
        }
    }

    private func turnFollowingTheReading(to number: Int) {
        guard number != currentPageNumber else { return }
        isPageLost = false
        openPage(number)
        let time = readingTime
        record?.pageEvents.append(.init(at: time, page: number, kind: .followed))
        appendLog(text: "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: [], note: "page follow: turned to page \(number)")
        autoTurnedTo = number
        autoTurnNoticeItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                if self?.autoTurnedTo == number { self?.autoTurnedTo = nil }
            }
        }
        autoTurnNoticeItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: item)
    }

    /// After a quiet spell at the end of a page, a following page of
    /// pictures only counts as reached.
    private func schedulePicturePageCheck() {
        pageFollowPauseItem?.cancel()
        guard let tracker, tracker.finishedPage, tracker.current < tracker.pageCount, !tracker.hasWords(tracker.current + 1) else { return }
        let capturedSession = sessionID
        let item = DispatchWorkItem { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.sessionID == capturedSession, self.isListening, var tracker = self.tracker else { return }
                let event = tracker.pause()
                self.tracker = tracker
                self.handle(event)
            }
        }
        pageFollowPauseItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + picturePagePause, execute: item)
    }

    /// A keyword for something drawn on the next page, a page of pictures
    /// only: the reader is looking at it.
    private func heardSomethingOnNextPage(_ soundID: String) {
        guard let number = currentPageNumber, bookPages.indices.contains(number) else { return }
        let next = bookPages[number]
        guard !next.hasWords, next.soundIDs.contains(soundID), var tracker else { return }
        let event = tracker.heardSomethingOnNextPage()
        self.tracker = tracker
        handle(event)
    }

    private static func makeCue(_ match: BookPage.Cue, page: Int, language: ReadingLanguage) -> PageCue? {
        if let hash = match.triggerHash, let length = match.triggerLength, length > 0 {
            return PageCue(page: page, soundID: match.soundID, patterns: [], hashed: HashedPhrase(hash: hash, length: length))
        }
        let whole = SoundCache.normalize(match.trigger, language: language)
        guard whole.count >= 2 else { return nil }
        var patterns = [whole]
        if language.isCharacterBased {
            if whole.count >= 6 { patterns.append(String(whole.suffix(4))) }
        } else {
            let words = match.trigger.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            if words.count >= 4 {
                patterns.append(SoundCache.normalize(words.suffix(3).joined(separator: " "), language: language))
            }
        }
        return PageCue(page: page, soundID: match.soundID, patterns: patterns, trigger: match.trigger)
    }

    /// Plays page cues whose phrase was just read. Each fires once per
    /// visit to its page. A cue of the next page means the reader has
    /// turned the page: the page follows, then the sound plays.
    private func runPageCues(_ text: String) {
        guard pageCues.contains(where: { !$0.fired }) else { return }
        // The longest trigger is 80 characters; look a little further back.
        let recent = String(text.suffix(120))
        let tail = SoundCache.normalize(recent, language: language)
        let words = PlanHash.tokens(recent, language)
        func heard(_ cue: PageCue) -> Bool {
            if cue.patterns.contains(where: { tail.contains($0) }) { return true }
            guard let hashed = cue.hashed, words.count >= hashed.length else { return false }
            return (0...(words.count - hashed.length)).contains {
                PlanHash.fnv1a(words[$0..<$0 + hashed.length].joined(separator: " ")) == hashed.hash
            }
        }
        var played: [String] = []
        for index in pageCues.indices where !pageCues[index].fired {
            let cue = pageCues[index]
            guard heard(cue) else { continue }
            if cue.page != currentPageNumber {
                // Only once this page is mostly read, and not when one of its
                // own cues has the same words.
                let readFar = tracker.map { $0.progress >= 0.5 || !$0.hasWords($0.current) } ?? false
                let ownCue = pageCues.contains { $0.page == currentPageNumber && !$0.fired && heard($0) }
                guard readFar, !ownCue else { continue }
                pageCues[index].fired = true
                if var tracker {
                    tracker.move(to: cue.page)
                    self.tracker = tracker
                }
                turnFollowingTheReading(to: cue.page)
                // Re-arming kept this cue fired; find it again.
                return runPageCuesAfterTurn(text, firstSound: cue.soundID, trigger: cue.trigger, played: played)
            }
            pageCues[index].fired = true
            if play(cue.soundID, text: text, trigger: cue.trigger) { played.append(cue.soundID) }
        }
        updateFiredCount()
        if !played.isEmpty {
            appendLog(text: String(text.suffix(60)), method: .page, waitMs: 0, analysisMs: 0, soundIDs: played)
        }
    }

    private func runPageCuesAfterTurn(_ text: String, firstSound: String, trigger: String?, played: [String]) {
        var played = played
        if play(firstSound, text: text, trigger: trigger) { played.append(firstSound) }
        updateFiredCount()
        appendLog(text: String(text.suffix(60)), method: .page, waitMs: 0, analysisMs: 0, soundIDs: played)
        runPageCues(text)
    }

    /// Plays a page cue's sound: ambience changes the scene.
    private func play(_ soundID: String, text: String, trigger: String?) -> Bool {
        // A shared plan's cue has no words on this phone: the last ones heard.
        let trigger = trigger.flatMap { $0.isEmpty ? nil : $0 } ?? Self.lastWords(of: text, language: language)
        if catalog.info(for: soundID)?.isAmbience == true {
            applyScene([soundID], sourceText: text, seconds: page?.ambienceSeconds)
            return true
        }
        return playSound(soundID, sourceText: text, position: text.count, source: .page, trigger: trigger)
    }

    /// The last few words heard.
    private static func lastWords(of text: String, language: ReadingLanguage, count: Int = 4) -> String {
        if language.isCharacterBased { return String(text.filter { !$0.isWhitespace && !$0.isPunctuation }.suffix(count + 2)) }
        return text.split(whereSeparator: \.isWhitespace).suffix(count).joined(separator: " ")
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
        // Speech recognition starts a new transcript.
        tracker?.transcriptRestarted()

        do {
            // A book's hints are set with its page (see armCurrentPage).
            if bookPages.isEmpty {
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
            if let page, let ambience = page.ambience, !ambience.isEmpty {
                applyScene(Set(ambience), sourceText: "", seconds: page.ambienceSeconds)
            } else if currentPageNumber == nil, let predictedScene {
                applyScene(Set(predictedScene), sourceText: "")
            }
            UIApplication.shared.isIdleTimerDisabled = true
        } catch {
            state = .error(error.localizedDescription)
        }
    }

    /// What was heard, for the reading record.
    private func recordHeard(_ text: String, fromBook: Bool?, quiet: Bool) {
        guard record != nil, !text.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        let heard = ReadingRecord.Heard(at: readingTime, page: currentPageNumber, text: text, fromBook: fromBook)
        record?.heard.append(heard)
        if fromBook == false { record?.offBook.append(heard) }
        if quiet { record?.quiet.append(heard) }
    }

    private func stopSession() {
        // The words since the last stretch sent off still belong in the record.
        if transcript.count > dispatchedLength {
            recordHeard(String(transcript.dropFirst(dispatchedLength)), fromBook: nil, quiet: false)
        }
        sessionID &+= 1
        pageFollowPauseItem?.cancel()
        pageFollowPauseItem = nil
        segmentWorkItem?.cancel()
        segmentWorkItem = nil
        keywordSettleWorkItem?.cancel()
        keywordSettleWorkItem = nil
        llmTasks.values.forEach { $0.cancel() }
        llmTasks.removeAll()
        speechService.stop()
        soundPlayer.stopAll()
        // Let the music or podcast paused for the reading carry on.
        releaseAudio()
        eventEngine.reset()
        soundCache.flush()
        cooldowns.removeAll()
        lastPlayedPosition.removeAll()
        lastEntityPosition.removeAll()
        currentScene.removeAll()
        ambienceEndedAt.removeAll()
        liveScene.removeAll()
        sceneIDs = []
        lastOneShot = nil
        lastPlayed = nil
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

        soundPlayer.onAmbienceEnded = { [weak self] soundID in
            MainActor.assumeIsolated { self?.ambienceEnded(soundID) }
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

        followPages(newTranscript)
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
        let window = language.isCharacterBased ? 30 : 80
        var start = text.index(text.endIndex, offsetBy: -window, limitedBy: text.startIndex) ?? text.startIndex
        if !language.isCharacterBased {
            // Don't start mid-word, or "then" could be scanned as "hen".
            while start > text.startIndex, text[text.index(before: start)].isLetter {
                start = text.index(before: start)
            }
        }
        let offset = text.distance(from: text.startIndex, to: start)
        let tail = String(text[start...])
        // How far an occurrence may shift between partial results (a
        // revised word before it) and still count as the same one.
        let tolerance = language.isCharacterBased ? 4 : 12

        // A scanned page decides when its own sounds play (the wolf howls
        // where the page says, not at every mention of the wolf).
        let pageEntities = Set(pageCues.compactMap { catalog.info(for: $0.soundID)?.entity })

        let analysisStart = currentTime()
        var played: [String] = []
        for match in eventEngine.matches(in: tail, language: language, settled: settled) {
            let end = offset + match.end
            guard !heardKeywords.contains(where: { $0.soundID == match.soundID && abs($0.end - end) <= tolerance }) else { continue }
            heardKeywords.append((match.soundID, end))
            heardSomethingOnNextPage(match.soundID)
            if let entity = catalog.info(for: match.soundID)?.entity, pageEntities.contains(entity) { continue }
            let keyword = Self.lastWords(of: String(tail.prefix(max(0, end - offset))), language: language, count: 2)
            if playSound(match.soundID, sourceText: tail, position: end, source: .keyword, trigger: keyword) {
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

        // Reading a prepared page: its own cues have it covered, so there's
        // nothing to ask the AI. Only what's said off the page is analyzed.
        let fromBook = page.flatMap { page in page.hasWords ? tracker?.isFromTheBook(segment) : nil }
        if let page, page.status == .ready, page.hasWords, let tracker, !tracker.isLost, fromBook ?? true {
            recordHeard(segment, fromBook: true, quiet: !lastPlayedPosition.values.contains { $0 > segmentStart })
            appendLog(text: segment, method: .page, waitMs: 0, analysisMs: 0, soundIDs: [], note: "from the book: no live analysis")
            return
        }
        // Whether anything played for it is known once the AI answers.
        recordHeard(segment, fromBook: fromBook, quiet: false)

        // The day's AI allowance is used up: keywords (and the cache) only.
        if let until = aiPausedUntil, currentTime() < until {
            let cachedSounds = soundCache.lookup(text: segment, language: language)
            let played = cachedSounds.filter { playAnalyzedSound($0, segment: segment, segmentStart: segmentStart, position: text.count, trigger: nil) }
            appendLog(text: segment, method: played.isEmpty ? .noMatch : .cache, waitMs: 0, analysisMs: 0, soundIDs: played, note: "daily limit: no live analysis")
            return
        }
        // The free plan's readings without a book are used up today.
        if let freeLimit, freeLimit.reading == record?.id {
            let cachedSounds = soundCache.lookup(text: segment, language: language)
            let played = cachedSounds.filter { playAnalyzedSound($0, segment: segment, segmentStart: segmentStart, position: text.count, trigger: nil) }
            appendLog(text: segment, method: played.isEmpty ? .noMatch : .cache, waitMs: 0, analysisMs: 0, soundIDs: played, note: "free plan: no live analysis")
            return
        }

        let analysisStart = currentTime()
        let waitMs = Int(analysisStart.timeIntervalSince(triggeredAt) * 1000)
        let segmentLanguage = language
        let context = String(text.prefix(segmentStart).suffix(contextLength))

        let cachedSounds = soundCache.lookup(text: segment, language: segmentLanguage)
        if !cachedSounds.isEmpty {
            let played = cachedSounds.filter {
                playAnalyzedSound($0, segment: segment, segmentStart: segmentStart, position: text.count, trigger: nil)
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
                if let notice = Self.notice(for: error) {
                    let lasting: Bool = {
                        switch notice {
                        case .freeLimit, .planLimit, .dailyLimit: return true
                        default: return false
                        }
                    }()
                    showNotice(notice, for: lasting ? 12 : nil)
                }
                if let until = aiPause(after: error) { aiPausedUntil = until }
                if let backendError = error as? BackendError, case .freeLimit = backendError { freeLimit = FreeLimit(reading: record?.id) }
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
            } else if playAnalyzedSound(
                soundID, segment: segment, segmentStart: segmentStart, position: position,
                trigger: oneShots.first { $0.id == soundID }?.trigger
            ) {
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
            let named = Set(sceneAmbience.filter(isAmbience))
            let scene = named.union(inlineAmbience)
            // Still the same scene: what plays plays out, and what has played stays quiet.
            applyScene(scene.filter { currentScene.contains($0) || !liveScene.contains($0) || inlineAmbience.contains($0) }, sourceText: segment)
            liveScene = named
            notes.append("scene: " + (scene.isEmpty ? "quiet" : scene.sorted().joined(separator: ", ")))
        } else {
            played += inlineAmbience.filter { playSound($0, sourceText: segment, position: position, source: .scene) }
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
        if stayedSilent, var record, let index = record.heard.lastIndex(where: { $0.text == segment }) {
            record.quiet.append(record.heard[index])
            self.record = record
        }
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

    /// Makes these the background sounds. `seconds` is how long the page's
    /// plan has them play; without it, they play the usual time. One that just
    /// played its time out stays quiet, unless the page asks for it longer.
    private func applyScene(_ asked: Set<String>, sourceText: String, seconds: Int? = nil) {
        let soundIDs = AmbienceTime.insists(seconds.map(TimeInterval.init)) ? asked : asked.filter { !isResting($0) }
        let events = soundIDs.sorted().compactMap { makeEvent($0, sourceText: sourceText, ambienceSeconds: seconds) }
        for soundID in currentScene where !soundIDs.contains(soundID) { soundStatus[soundID] = nil }
        // The player reports, during the call, the ones it has to download.
        for event in events where soundStatus[event.soundID] != .downloading { soundStatus[event.soundID] = nil }
        soundPlayer.setAmbience(events)
        for event in events where !currentScene.contains(event.soundID) {
            addRecentEffect(event)
            let time = readingTime
            record?.played.append(.init(at: time, page: currentPageNumber, soundID: event.soundID, source: .scene))
        }
        currentScene = soundIDs
        sceneIDs = soundIDs.sorted()
    }

    private func isResting(_ soundID: String) -> Bool {
        guard !currentScene.contains(soundID), let ended = ambienceEndedAt[soundID] else { return false }
        return currentTime().timeIntervalSince(ended) < AmbienceTime.rest
    }

    private func ambienceEnded(_ soundID: String) {
        guard currentScene.remove(soundID) != nil else { return }
        ambienceEndedAt[soundID] = currentTime()
        sceneIDs = currentScene.sorted()
    }

    /// Plays a sound found by cache/LLM unless the keyword path already
    /// played it, or another sound of the same thing (a wolf's howl, then
    /// its growl), for this stretch of text.
    private func playAnalyzedSound(_ soundID: String, segment: String, segmentStart: Int, position: Int, trigger: String?) -> Bool {
        if let lastPosition = lastPlayedPosition[soundID], lastPosition > segmentStart {
            return false
        }
        if let entity = catalog.info(for: soundID)?.entity,
           let lastPosition = lastEntityPosition[entity], lastPosition > segmentStart {
            return false
        }
        return playSound(soundID, sourceText: segment, position: position, source: .live, trigger: trigger)
    }

    // MARK: - Playback

    /// What the parent said instead of this sound here, if they did.
    private func feedbackRule(for soundID: String) -> SoundFeedback? {
        feedback.last { $0.applies(to: soundID, page: currentPageNumber) }
    }

    @discardableResult
    private func playSound(
        _ soundID: String, sourceText: String, position: Int,
        source: ReadingRecord.Source = .live, trigger: String? = nil
    ) -> Bool {
        // Marked wrong here: the parent's choice plays instead, or nothing.
        if source != .replacement, let rule = feedbackRule(for: soundID) {
            appendLog(text: trigger ?? "", method: .info, waitMs: 0, analysisMs: 0, soundIDs: rule.replacement.map { [$0] } ?? [],
                      note: "marked wrong here: \(soundID) → \(rule.replacement ?? "no sound")")
            guard let replacement = rule.replacement, replacement != soundID else { return false }
            return playSound(replacement, sourceText: sourceText, position: position, source: .replacement, trigger: trigger)
        }
        let now = currentTime()
        if let lastFired = cooldowns[soundID], now.timeIntervalSince(lastFired) < cooldownInterval {
            return false
        }
        if catalog.info(for: soundID)?.isAmbience == true, isResting(soundID) { return false }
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
            lastPlayed = PlayedSound(id: event.id, soundID: soundID, trigger: trigger, page: currentPageNumber, source: source)
        }
        let time = readingTime
        record?.played.append(.init(at: time, page: currentPageNumber, soundID: soundID, source: source, trigger: trigger))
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
            markRecorded(soundID) { $0.late = true }
            soundStatus[soundID] = .nextTime
            showNotice(.downloadedLate(soundID: soundID), for: 6)
            phase = "arrived too late, plays next time"
        case .failed:
            markRecorded(soundID) { $0.failed = true }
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

    private func markRecorded(_ soundID: String, _ change: (inout ReadingRecord.Played) -> Void) {
        guard let index = record?.played.lastIndex(where: { $0.soundID == soundID }) else { return }
        change(&record!.played[index])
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
        if let backendError = error as? BackendError, case .dailyLimit = backendError { return .dailyLimit }
        if let backendError = error as? BackendError, case .freeLimit(let perDay) = backendError { return .freeLimit(perDay: perDay) }
        if let backendError = error as? BackendError, case .planLimit(let until) = backendError { return .planLimit(until: until) }
        return .serviceTrouble
    }

    private func makeEvent(_ soundID: String, sourceText: String, ambienceSeconds: Int? = nil) -> StoryEvent? {
        guard let info = catalog.info(for: soundID) else { return nil }
        return StoryEvent(
            id: UUID(),
            type: info.type,
            entity: info.entity,
            soundID: soundID,
            intensity: info.intensity,
            delayMilliseconds: 0,
            cooldownSeconds: cooldownInterval,
            sourceText: sourceText,
            ambienceSeconds: ambienceSeconds.map(TimeInterval.init)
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
