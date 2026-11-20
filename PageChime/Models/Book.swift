import Foundation

/// One photo of the book: a page, or a two-page spread.
struct BookPage: Equatable, Identifiable {
    enum Status: Equatable {
        /// Photographed; waiting its turn.
        case waiting
        /// Text recognition on the phone.
        case reading
        /// Finding its sounds on the server.
        case analyzing
        case ready
        /// No words found (a picture-only page, or a blurry photo). While
        /// reading it, keyword sounds still play.
        case noText
        /// The photo couldn't be read, or the server couldn't be reached.
        case failed(String)
    }

    /// A sound on the page and the words that set it off.
    struct Cue: Equatable, Identifiable {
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

    var id: Int { number }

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
        if case .failed = status { return !text.isEmpty }
        return false
    }

    /// Every sound the page may play.
    var soundIDs: [String] {
        var seen = Set<String>()
        return (cues.map(\.soundID) + (ambience ?? [])).filter { seen.insert($0).inserted }
    }
}

/// Where preparing the book has got, for the progress line.
struct BookProgress: Equatable {
    let total: Int
    /// Pages whose text has been read (or failed to be).
    let read: Int
    /// Pages fully prepared (or failed).
    let settled: Int
    let soundCount: Int

    init(_ pages: [BookPage]) {
        total = pages.count
        read = pages.filter { ![.waiting, .reading].contains($0.status) }.count
        settled = pages.filter(\.isSettled).count
        soundCount = Set(pages.flatMap(\.soundIDs)).count
    }

    var isDone: Bool { total > 0 && settled == total }
}
