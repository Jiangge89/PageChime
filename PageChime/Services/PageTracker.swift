import Foundation

/// Works out which page of a photographed book is being read, from what
/// speech recognition hears: the last few words are compared with each
/// page's text, favouring the open page and the next one. A page takes over
/// only when it matches clearly better twice in a row, so the page doesn't
/// flicker on a shared phrase. Pure logic, no timers: the caller reports
/// pauses.
struct PageTracker {
    enum Event: Equatable {
        /// The reader has moved on to (or back to) this page.
        case turned(to: Int)
        /// What's being said hasn't matched any page for a while (talking
        /// about the pictures, or skipping around).
        case lost
        /// Back on a page after being lost.
        case found(Int)
    }

    /// 1-based.
    private(set) var current: Int
    private(set) var isLost = false
    /// How far into the current page the reader has got, 0...1.
    private(set) var progress: Double = 0

    private let language: ReadingLanguage
    /// Each page's word (Chinese: character) n-grams, hashed as in shared
    /// plans, with the position of each one in the page (-1 when only the
    /// shared plan's fingerprint is known, not the text).
    private var grams: [[UInt32: Int]] = []
    /// Grams of the current page heard so far, for progress through a page
    /// known only by its fingerprint.
    private var heard: Set<UInt32> = []
    private var gramCounts: [Int] = []
    /// Pages with too few words to follow.
    private var wordless: Set<Int> = []
    private var candidate: (page: Int, streak: Int)?
    /// Recent words that matched no page.
    private var offPageWords = 0
    /// Transcript already looked at, so revisions of the same words count once.
    private var lastTail: [String] = []

    /// Grams per page: English word pairs, Chinese 3-character runs. Short
    /// enough that a misheard word spoils only a couple of them.
    private var n: Int { language.isCharacterBased ? 3 : 2 }
    /// How much recent speech is compared: about 8 words, 12 characters.
    private var window: Int { language.isCharacterBased ? 12 : 8 }
    /// Unmatched speech before the page counts as lost.
    private var lostAfter: Int { language.isCharacterBased ? 40 : 20 }

    init(pages: [String], language: ReadingLanguage, current: Int = 1) {
        self.language = language
        self.current = max(1, current)
        update(pages: pages)
    }

    /// A book's pages: their text, or, for a book from a shared plan with
    /// only its cover photographed, their fingerprints.
    init(book: [BookPage], language: ReadingLanguage, current: Int = 1) {
        self.language = language
        self.current = max(1, current)
        update(book: book)
    }

    /// New or retaken page text, as the book is prepared.
    mutating func update(pages: [String]) {
        update(book: pages.enumerated().map { BookPage(number: $0.offset + 1, text: $0.element) })
    }

    mutating func update(book: [BookPage]) {
        grams = book.map { page in
            if page.text.isEmpty, let fingerprint = page.fingerprint {
                return Dictionary(fingerprint.map { ($0, -1) }, uniquingKeysWith: { a, _ in a })
            }
            return Self.positionedGrams(Self.tokens(page.text, language), n)
        }
        gramCounts = grams.map(\.count)
        wordless = Set(grams.indices.filter { grams[$0].count < 1 }.map { $0 + 1 })
    }

    var pageCount: Int { grams.count }

    func hasWords(_ page: Int) -> Bool { !wordless.contains(page) }

    /// The reader turned the page by hand; follow on from there.
    mutating func move(to page: Int) {
        guard (1...max(1, pageCount)).contains(page) else { return }
        current = page
        candidate = nil
        progress = 0
        heard = []
        isLost = false
        offPageWords = 0
    }

    /// The current page has been read to (about) its end.
    var finishedPage: Bool { progress >= 0.9 }

    /// Looks at the end of the growing transcript. Returns what changed.
    mutating func observe(_ transcript: String) -> Event? {
        let words = Self.tokens(transcript, language)
        let tail = Array(words.suffix(window))
        guard tail.count >= n else { return nil }
        // A revision of the same last words isn't new evidence.
        guard tail != lastTail else { return nil }
        let newWords = Self.newWordCount(old: lastTail, new: tail)
        lastTail = tail

        let recent = Self.positionedGrams(tail, n)
        guard !recent.isEmpty else { return nil }
        var scores: [Int: Double] = [:]
        for page in 1...max(1, pageCount) where page <= pageCount {
            let pageGrams = grams[page - 1]
            guard !pageGrams.isEmpty else { continue }
            let hits = recent.keys.filter { pageGrams[$0] != nil }.count
            scores[page] = Double(hits) / Double(recent.count)
        }

        // Where on the current page the reader is.
        if let currentGrams = grams[safe: current - 1], !currentGrams.isEmpty, (scores[current] ?? 0) >= 0.5 {
            progress = max(progress, Self.progress(recent.keys, on: currentGrams, heard: &heard))
        }

        let currentScore = scores[current] ?? 0
        let best = scores
            .filter { $0.key != current }
            .map { (page: $0.key, weighted: $0.value * prior($0.key), raw: $0.value) }
            .max { $0.weighted < $1.weighted }

        if currentScore >= 0.5 || scores.values.contains(where: { $0 >= 0.5 }) {
            offPageWords = 0
        } else {
            offPageWords += newWords
        }

        // A likely page needs to win twice in a row; a far one (skipping
        // ahead, going back to reread) needs a near-perfect match a few times.
        let needed = best.map { $0.weighted >= 0.5 ? 2 : ($0.raw >= 0.85 ? 3 : Int.max) } ?? Int.max
        if let best, needed < Int.max, best.raw > currentScore + 0.25 {
            let streak = candidate?.page == best.page ? candidate!.streak + 1 : 1
            candidate = (best.page, streak)
            if streak >= needed {
                let wasLost = isLost
                move(to: best.page)
                // The words that moved us are already on the new page.
                progress = Self.progress(recent.keys, on: grams[best.page - 1], heard: &heard)
                return wasLost ? .found(best.page) : .turned(to: best.page)
            }
            return nil
        }
        candidate = nil
        if isLost, currentScore >= 0.5 {
            isLost = false
            return .found(current)
        }
        if !isLost, offPageWords >= lostAfter {
            isLost = true
            return .lost
        }
        return nil
    }

    /// Whether `text` is the book being read (the open page or its
    /// neighbours), as opposed to the reader talking about it. Nil when
    /// it's too short to tell.
    func isFromTheBook(_ text: String) -> Bool? {
        let recent = Self.positionedGrams(Self.tokens(text, language), n)
        guard recent.count >= 2 else { return nil }
        let nearby = (current - 1...current + 1).compactMap { grams[safe: $0 - 1] }
        let hits = recent.keys.filter { gram in nearby.contains { $0[gram] != nil } }.count
        return Double(hits) / Double(recent.count) >= 0.5
    }

    /// The reader has been quiet for a while. If the current page was read
    /// to its end and the next page has no words, they're looking at its
    /// pictures now.
    mutating func pause() -> Event? {
        guard finishedPage, current < pageCount, wordless.contains(current + 1) else { return nil }
        move(to: current + 1)
        return .turned(to: current)
    }

    /// The reader named something drawn on the next page (a keyword for one
    /// of its sounds) right after finishing this one.
    mutating func heardSomethingOnNextPage() -> Event? {
        guard finishedPage || wordless.contains(current), current < pageCount, wordless.contains(current + 1) else { return nil }
        move(to: current + 1)
        return .turned(to: current)
    }

    /// The speech recognizer starts a new transcript (after a pause).
    mutating func transcriptRestarted() {
        lastTail = []
        candidate = nil
    }

    /// How likely a jump to `page` is: the next page most, then the one
    /// after or the one before; anywhere else far less. Once lost, any page.
    private func prior(_ page: Int) -> Double {
        if isLost { return 0.9 }
        switch page - current {
        case 1: return 1
        case 2: return wordless.contains(current + 1) ? 1 : 0.7
        case -1: return 0.6
        default: return 0.35
        }
    }

    // MARK: - Text

    /// Words (Chinese: characters), lowercased, without punctuation.
    static func tokens(_ text: String, _ language: ReadingLanguage) -> [String] {
        PlanHash.tokens(text, language)
    }

    /// Each n-gram's hash and the index of its last occurrence.
    static func positionedGrams(_ tokens: [String], _ n: Int) -> [UInt32: Int] {
        guard tokens.count >= n else { return [:] }
        var result: [UInt32: Int] = [:]
        for start in 0...(tokens.count - n) {
            result[PlanHash.fnv1a(tokens[start..<start + n].joined(separator: " "))] = start
        }
        return result
    }

    /// How far into a page `recent` reaches: by position where the text is
    /// known, otherwise by how much of the page has been heard.
    private static func progress(_ recent: Dictionary<UInt32, Int>.Keys, on page: [UInt32: Int], heard: inout Set<UInt32>) -> Double {
        let hits = recent.filter { page[$0] != nil }
        guard !page.isEmpty, !hits.isEmpty else { return 0 }
        if let reached = hits.compactMap({ page[$0] }).max(), reached >= 0 {
            return Double(reached + 1) / Double(page.count)
        }
        heard.formUnion(hits)
        // Reading rarely catches every pair; most of them is the whole page.
        return min(1, Double(heard.count) / (Double(page.count) * 0.8))
    }

    /// Words at the end of `new` that weren't at the end of `old`.
    private static func newWordCount(old: [String], new: [String]) -> Int {
        guard !old.isEmpty else { return new.count }
        for shift in 0...new.count {
            let overlap = new.count - shift
            if overlap <= old.count, Array(old.suffix(overlap)) == Array(new.prefix(overlap)) { return shift }
        }
        return new.count
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
