import Foundation

/// One photo of the book: a page, or a two-page spread.
struct BookPage: Equatable, Identifiable, Codable {
    enum Status: Equatable, Codable {
        /// Photographed; waiting its turn.
        case waiting
        /// Text recognition on the phone.
        case reading
        /// Finding its sounds on the server.
        case analyzing
        case ready
        /// No words found (a picture-only page, or a blurry photo), and its
        /// picture wasn't analyzed. While reading it, keyword sounds still play.
        case noText
        /// The photo couldn't be read, or the server couldn't be reached.
        case failed(String)
    }

    /// A sound on the page and the words that set it off.
    struct Cue: Equatable, Identifiable, Codable {
        let soundID: String
        /// The words on the page that start the sound.
        let trigger: String
        let isAmbience: Bool
        let type: StoryEventType
        var id: String { soundID + "|" + trigger }
    }

    let number: Int
    var text = ""
    var status: Status = .waiting
    /// In reading order.
    var cues: [Cue] = []
    /// Ambience at the top of the page, or nil to keep the current scene.
    var ambience: [String]?
    /// Sounds the following pages will probably need.
    var upcoming: [String] = []
    /// Things drawn on the page that make a sound (a parent pointing at the
    /// duck), downloaded ahead so their keyword plays at once.
    var elements: [String] = []
    /// For a page without words: a sound played on turning to it.
    var arrival: String?
    /// A small copy of the photo is kept for the server to look at.
    var hasPicture = false

    var id: Int { number }

    /// Words were found on the page.
    var hasWords: Bool { text.count >= 3 }

    /// Done preparing, one way or another.
    var isSettled: Bool {
        switch status {
        case .ready, .noText, .failed: return true
        case .waiting, .reading, .analyzing: return false
        }
    }

    /// Analysis failed but the text was read, so it can be retried without
    /// a new photo.
    var canRetry: Bool {
        if case .failed = status { return !text.isEmpty || hasPicture }
        return false
    }

    /// Every sound the page may play.
    var soundIDs: [String] {
        var seen = Set<String>()
        return (cues.map(\.soundID) + (ambience ?? []) + elements + [arrival].compactMap { $0 })
            .filter { seen.insert($0).inserted }
    }
}

/// How many of the book's sounds are on the phone.
struct BookDownloads: Equatable {
    let ready: Int
    let total: Int
}

/// Where preparing the book has got, for the progress line.
struct BookProgress: Equatable {
    /// The whole-book overview is being worked out.
    var understandingBook = false
    /// Of the book's sounds, how many are on the phone, when known.
    var downloads: BookDownloads?

    let total: Int
    /// Pages whose text has been read (or failed to be).
    let read: Int
    /// Pages fully prepared (or failed).
    let settled: Int
    let soundCount: Int

    init(_ pages: [BookPage], understandingBook: Bool = false, downloads: BookDownloads? = nil) {
        self.understandingBook = understandingBook
        self.downloads = downloads
        total = pages.count
        read = pages.filter { ![.waiting, .reading].contains($0.status) }.count
        settled = pages.filter(\.isSettled).count
        soundCount = Set(pages.flatMap(\.soundIDs)).count
    }

    /// Every page prepared and every sound downloaded.
    var isDone: Bool { total > 0 && settled == total && (downloads.map { $0.ready >= $0.total } ?? true) }
}

/// A photographed book on the bookshelf: its pages' text and sound plan,
/// kept on this phone only, so it can be read again without photos or AI.
struct StoredBook: Codable, Identifiable, Equatable {
    let id: UUID
    var title: String
    /// The parent gave it a name; otherwise it's named from page 1.
    var titleIsCustom = false
    var language: ReadingLanguage
    let createdAt: Date
    var lastReadAt: Date?
    var pages: [BookPage]
    var overview: BookOverview?
    /// From the barcode on the back cover, if photographed.
    var isbn: String?

    var lastUsed: Date { lastReadAt ?? createdAt }

    /// A name from the first line of words in the book.
    static func title(from pages: [BookPage], language: ReadingLanguage, date: Date) -> String {
        let firstLine = pages.lazy.compactMap { page in
            page.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.count >= 3 }
        }.first
        if let firstLine {
            let limit = language == .chinese ? 16 : 40
            return firstLine.count > limit ? String(firstLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : firstLine
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.locale = Locale(identifier: language == .chinese ? "zh_CN" : "en_US")
        return (language == .chinese ? "拍于 " : "Photographed ") + formatter.string(from: date)
    }
}
