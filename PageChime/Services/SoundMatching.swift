import Foundation

struct LLMSoundMatch {
    let id: String
    let trigger: String
}

struct SoundAnalysis {
    /// Sounds triggered by the new text.
    let sounds: [LLMSoundMatch]
    /// Ambience beds for the current scene, or nil if the scene is unchanged.
    let ambience: [String]?
    /// Sounds the story makes likely soon, to download ahead of time.
    var upcoming: [String] = []
    /// Phrases in the new text that call for a sound the library doesn't
    /// have yet ("" when the model gave none).
    var missing: [String] = []
}

/// Sound cues for a whole book page, found before it is read aloud.
struct PageAnalysis {
    /// One-shots and mid-page ambience changes, in reading order, each with
    /// the phrase from the page that sets it off.
    let cues: [LLMSoundMatch]
    /// Ambience at the top of the page (from its text or its picture), or
    /// nil to keep the current scene.
    let ambience: [String]?
    /// How long this page's background sounds play; nil for the usual time.
    var ambienceSeconds: Int?
    /// Sounds the following pages will probably need.
    let upcoming: [String]
    /// Things drawn on the page that make a sound, beyond the cues.
    var elements: [String] = []
    /// For a page without words: a sound to play on reaching it.
    var arrival: String?
    /// This month's free scans were used up, so only the page's words were analyzed.
    var pictureSkipped = false
}

/// What is sent to analyze one page.
struct PageAnalysisRequest: Equatable {
    var text: String
    /// The end of the page before.
    var context = ""
    /// The start of the page after.
    var next = ""
    /// The whole book's overview, if there is one.
    var overview = ""
    var pageNumber: Int?
    /// A small JPEG of the page, when pictures are analyzed.
    var picture: Data?
    /// The book's ISBN, if its barcode was photographed: the page is then
    /// added to the book's shared plan.
    var isbn: String?
    var language: ReadingLanguage = .english
    /// The book these photos are of (its id), so the server counts a free
    /// whole-book scan once however many pages, retakes and re-analyses it has.
    var scanID: String?
}

/// Who and what the whole book is about, in sounds.
struct BookOverview: Equatable, Codable {
    /// Sent with each page, so the page is analyzed knowing the whole story.
    let brief: String
    /// Every sound the book will probably need.
    let sounds: [String]
}

/// Sounds a book will probably need, guessed from its cover alone.
struct CoverPrediction: Equatable {
    let sounds: [String]
    let ambience: [String]
}

protocol PageAnalyzing: AnyObject {
    func analyzePage(_ request: PageAnalysisRequest) async throws -> PageAnalysis
    /// The whole book from every page's text (no pictures).
    func overview(of pages: [String]) async throws -> BookOverview
    /// The same, kept with the book's shared plan when it has an ISBN.
    func overview(of pages: [String], isbn: String?, language: ReadingLanguage) async throws -> BookOverview
    /// Another family's plan for this book, or nil if there's none yet.
    func sharedPlan(isbn: String, language: ReadingLanguage) async throws -> SharedBookPlan?
    /// A guess from the cover's words and picture, when nothing else is known.
    func predictFromCover(title: String, picture: Data?, language: ReadingLanguage) async throws -> CoverPrediction
}

extension PageAnalyzing {
    func overview(of pages: [String], isbn: String?, language: ReadingLanguage) async throws -> BookOverview {
        try await overview(of: pages)
    }

    func sharedPlan(isbn: String, language: ReadingLanguage) async throws -> SharedBookPlan? { nil }

    func predictFromCover(title: String, picture: Data?, language: ReadingLanguage) async throws -> CoverPrediction {
        CoverPrediction(sounds: [], ambience: [])
    }
}

protocol SoundMatching: AnyObject {
    /// - Parameters:
    ///   - text: Newly read text.
    ///   - context: The story read just before it, for understanding the scene.
    func analyze(text: String, context: String) async throws -> SoundAnalysis
}

/// Told which reading live analysis is for, so the server can count the
/// free plan's readings without a book.
protocol ReadingTagging: AnyObject {
    func tagReading(id: UUID, mode: ReadingMode)
}

extension Notification.Name {
    /// The server analyzed a page without its picture: this month's free scans are used up.
    static let freeScansUsedUp = Notification.Name("PageChimeFreeScansUsedUp")
}
