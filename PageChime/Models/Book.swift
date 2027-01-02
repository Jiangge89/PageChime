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
        /// For a book from a shared plan with only its cover photographed:
        /// the trigger's hash and length in words, in place of its words.
        var triggerHash: UInt32?
        var triggerLength: Int?
        var id: String { soundID + "|" + trigger + (triggerHash.map { "#\($0)" } ?? "") }
    }

    let number: Int
    var text = ""
    var status: Status = .waiting
    /// In reading order.
    var cues: [Cue] = []
    /// Ambience at the top of the page, or nil to keep the current scene.
    var ambience: [String]?
    /// How long this page's background sounds play, in seconds, judged from
    /// its words and picture; nil (older plans) for the usual time.
    var ambienceSeconds: Int?
    /// Sounds the following pages will probably need.
    var upcoming: [String] = []
    /// Things drawn on the page that make a sound (a parent pointing at the
    /// duck), downloaded ahead so their keyword plays at once.
    var elements: [String] = []
    /// For a page without words: a sound played on turning to it.
    var arrival: String?
    /// A small copy of the photo is kept for the server to look at.
    var hasPicture = false
    /// Its sounds came from another family's plan for this book.
    var isShared = false
    /// Hashes of the page's word pairs, when only a shared plan (no photo
    /// of the page) is on this phone.
    var fingerprint: [UInt32]?

    var id: Int { number }

    init(number: Int, text: String = "", status: Status = .waiting) {
        self.number = number
        self.text = text
        self.status = status
    }

    private enum CodingKeys: String, CodingKey {
        case number, text, status, cues, ambience, ambienceSeconds, upcoming, elements, arrival, hasPicture, isShared, fingerprint
    }

    /// Books saved by an earlier version may lack the newer fields.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        number = try c.decode(Int.self, forKey: .number)
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        status = try c.decodeIfPresent(Status.self, forKey: .status) ?? .waiting
        cues = try c.decodeIfPresent([Cue].self, forKey: .cues) ?? []
        ambience = try c.decodeIfPresent([String].self, forKey: .ambience)
        ambienceSeconds = try c.decodeIfPresent(Int.self, forKey: .ambienceSeconds)
        upcoming = try c.decodeIfPresent([String].self, forKey: .upcoming) ?? []
        elements = try c.decodeIfPresent([String].self, forKey: .elements) ?? []
        arrival = try c.decodeIfPresent(String.self, forKey: .arrival)
        hasPicture = try c.decodeIfPresent(Bool.self, forKey: .hasPicture) ?? false
        isShared = try c.decodeIfPresent(Bool.self, forKey: .isShared) ?? false
        fingerprint = try c.decodeIfPresent([UInt32].self, forKey: .fingerprint)
    }

    /// Words were found on the page.
    var hasWords: Bool { text.count >= 3 || !(fingerprint ?? []).isEmpty }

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
    /// Only the cover was photographed, and nobody had shared the book:
    /// the sounds guessed from it, so it can be read again without asking.
    var coverGuess: CoverGuess?
    /// Sounds the parent said were wrong in this book, and what plays instead.
    var feedback: [SoundFeedback]?
    /// The sound plan's version: 1 as photographed, one more after each
    /// improvement from readings (`BookImprover`). Nil is 1.
    var planVersion: Int?
    /// Readings were sent to improve it, and the new plan isn't here yet.
    var awaitingImprovement: Bool?
    /// What the last improvement changed.
    var improvementChanges: PlanChanges?
    /// Other families' improvements to the book's shared plan (by ISBN), and
    /// this family's part in them (SharedImprovements.swift).
    var sharedImprovements: SharedImprovements?

    var lastUsed: Date { lastReadAt ?? createdAt }

    /// Known only by its cover: no pages, sounds guessed.
    var isCoverOnly: Bool { pages.isEmpty && coverGuess != nil }

    /// A name from the first line of words in the book.
    static func title(from pages: [BookPage], language: ReadingLanguage, date: Date) -> String {
        let firstLine = pages.lazy.compactMap { page in
            page.text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.first { $0.count >= 3 }
        }.first
        if let firstLine {
            let limit = language.isCharacterBased ? 16 : 40
            return firstLine.count > limit ? String(firstLine.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…" : firstLine
        }
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.locale = Locale(identifier: language.profile.localeIdentifier)
        // The book's name, in the book's language rather than the app's.
        return language.profile.photographedLabel + formatter.string(from: date)
    }
}

/// Sounds guessed from a book's cover and title.
struct CoverGuess: Codable, Equatable {
    var sounds: [String]
    var ambience: [String]
}

/// A sound the parent marked wrong in a book: it doesn't play there again on
/// this phone; another sound plays in its place, or none.
extension StoredBook {
    /// The same book changed on two phones: the newer sound plan (an
    /// improvement), a rename made on either, and every sound marked wrong
    /// on either (the later mark for the same sound on the same page).
    static func merged(local: StoredBook, remote: StoredBook) -> StoredBook {
        var merged = (remote.planVersion ?? 0) > (local.planVersion ?? 0) ? remote : local
        if local.titleIsCustom {
            merged.title = local.title
            merged.titleIsCustom = true
        } else if remote.titleIsCustom {
            merged.title = remote.title
            merged.titleIsCustom = true
        }
        var marks: [String: SoundFeedback] = [:]
        var order: [String] = []
        for mark in (remote.feedback ?? []) + (local.feedback ?? []) {
            let key = "\(mark.page.map(String.init) ?? "-")|\(mark.soundID)"
            if let earlier = marks[key] {
                if mark.at > earlier.at { marks[key] = mark }
            } else {
                marks[key] = mark
                order.append(key)
            }
        }
        let feedback = order.compactMap { marks[$0] }
        merged.feedback = feedback.isEmpty ? nil : feedback
        merged.lastReadAt = [local.lastReadAt, remote.lastReadAt].compactMap { $0 }.max()
        return merged
    }
}

struct SoundFeedback: Codable, Equatable {
    /// The page it was on; nil for a book without pages (cover only), where
    /// it holds for the whole book.
    var page: Int?
    var soundID: String
    /// Played in its place; nil for no sound there.
    var replacement: String?
    /// The words that set it off, when known.
    var trigger: String?
    var at: Date

    func applies(to soundID: String, page: Int?) -> Bool {
        self.soundID == soundID && (self.page == nil || self.page == page)
    }
}
