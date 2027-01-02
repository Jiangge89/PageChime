import Foundation

// Improvements shared across families (docs/book-centered-design.md, stage I;
// backend/src/sharing.ts). A family's improved book votes on the book's
// shared plan; edits several families agree on, or that a parent asked for
// with "that's wrong", change it and give it a new version. A family with
// the book already on its shelf gets those edits the next time it opens the
// book (never while reading), and the book page thanks the families who
// improved it.

/// Where a book on this shelf stands with its shared plan.
struct SharedImprovements: Codable, Equatable {
    /// The shared plan's version this book has caught up with.
    var version: Int
    /// Families whose improvements the shared plan took.
    var families: Int
    /// This family's edits the shared plan took.
    var accepted: Int
    /// This family's edits waiting for another family to agree.
    var pending: Int
    /// Other families' edits put into this book's pages, all told.
    var applied: Int
}

extension SharedBookPlan {
    /// This family's part (GET /v1/books/<isbn> with a session).
    struct Mine: Decodable, Equatable {
        let accepted: Int
        let pending: Int
    }

    /// An accepted edit; `page` indexes `pages`.
    struct Change: Decodable, Equatable {
        let version: Int
        let page: Int
        let edit: Edit
    }

    enum Edit: Decodable, Equatable {
        case addCue(Cue)
        case removeCue(id: String, pos: Double)
        case addElement(String)
        case removeElement(String)
        case ambience([String], seconds: Int?)
        /// From a newer server: skipped.
        case unknown

        private enum Keys: String, CodingKey { case kind, cue, id, pos, ids, seconds }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Keys.self)
            switch try c.decode(String.self, forKey: .kind) {
            case "addCue": self = .addCue(try c.decode(Cue.self, forKey: .cue))
            case "removeCue": self = .removeCue(id: try c.decode(String.self, forKey: .id), pos: try c.decode(Double.self, forKey: .pos))
            case "addElement": self = .addElement(try c.decode(String.self, forKey: .id))
            case "removeElement": self = .removeElement(try c.decode(String.self, forKey: .id))
            case "ambience": self = .ambience(try c.decode([String].self, forKey: .ids), seconds: try c.decodeIfPresent(Int.self, forKey: .seconds))
            default: self = .unknown
            }
        }
    }

    /// Same sound this close on the page (0...1): the same cue (as on the server).
    static let near = 0.2

    /// The book with the edits other families' improvements made since it
    /// last caught up, on the pages it shares with this plan, and the plan's
    /// version and credits. Edits are idempotent: one already in the book
    /// changes nothing. A sound this family marked wrong isn't put back.
    func applyChanges(to stored: StoredBook, catalog: SoundCatalogProviding) -> StoredBook {
        var book = stored
        let since = stored.sharedImprovements?.version ?? 0
        let language = stored.language
        let matched = matchIndices(stored.pages, language: language)
        var applied = 0
        for change in (changes ?? []).filter({ $0.version > since }).sorted(by: { $0.version < $1.version }) {
            for (number, index) in matched where index == change.page {
                guard let i = book.pages.firstIndex(where: { $0.number == number }) else { continue }
                if Self.apply(change.edit, to: &book.pages[i], feedback: stored.feedback ?? [], language: language, catalog: catalog) {
                    applied += 1
                }
            }
        }
        book.sharedImprovements = SharedImprovements(
            version: max(version ?? 1, since),
            families: families ?? 0,
            accepted: mine?.accepted ?? 0,
            pending: mine?.pending ?? 0,
            applied: (stored.sharedImprovements?.applied ?? 0) + applied
        )
        return book
    }

    /// Where a phrase starts in the page's words, 0...1.
    private static func position(of trigger: String, in words: [String], language: ReadingLanguage) -> Double? {
        let phrase = PlanHash.tokens(trigger, language)
        guard !phrase.isEmpty, words.count >= phrase.count else { return nil }
        guard let start = (0...(words.count - phrase.count)).first(where: { Array(words[$0..<$0 + phrase.count]) == phrase }) else { return nil }
        return words.count > 1 ? Double(start) / Double(words.count - 1) : 0
    }

    /// True if the page changed.
    static func apply(_ edit: Edit, to page: inout BookPage, feedback: [SoundFeedback], language: ReadingLanguage, catalog: SoundCatalogProviding) -> Bool {
        let words = PlanHash.tokens(page.text, language)
        let hasText = page.text.count >= 3
        let number = page.number
        let markedWrong = { (id: String) in feedback.contains { $0.applies(to: id, page: number) } }
        switch edit {
        case .addCue(let cue):
            guard !markedWrong(cue.id), let info = catalog.info(for: cue.id) else { return false }
            if hasText {
                let probe = Page(position: page.number, fingerprint: [], hasText: true, cues: [cue], ambience: nil, elements: [], arrival: nil, upcoming: [], matches: 0)
                guard let match = cues(of: probe, in: page.text, language: language).first else { return false }
                // The page has this sound here already, maybe on other words.
                let at = position(of: match.trigger, in: words, language: language) ?? cue.pos
                let already = page.cues.contains { existing in
                    existing.soundID == cue.id && abs((position(of: existing.trigger, in: words, language: language) ?? at) - at) <= near + 1e-9
                }
                guard !already else { return false }
                page.cues.append(BookPage.Cue(soundID: cue.id, trigger: match.trigger, isAmbience: info.isAmbience, type: info.type))
                // Reading order (a cue whose phrase isn't found keeps its place at the end).
                let place = { (cue: BookPage.Cue) in position(of: cue.trigger, in: words, language: language) ?? 2 }
                page.cues = page.cues.enumerated()
                    .sorted { place($0.element) == place($1.element) ? $0.offset < $1.offset : place($0.element) < place($1.element) }
                    .map(\.element)
                return true
            }
            guard !(page.fingerprint ?? []).isEmpty else { return false }
            guard !page.cues.contains(where: { $0.soundID == cue.id && $0.triggerHash == cue.hash }) else { return false }
            page.cues.append(BookPage.Cue(soundID: cue.id, trigger: "", isAmbience: info.isAmbience, type: info.type, triggerHash: cue.hash, triggerLength: cue.len))
            return true
        case .removeCue(let id, let pos):
            // The nearest cue of that sound; one known only by its hash has no place, and goes.
            let candidates = page.cues.indices.filter { page.cues[$0].soundID == id }.compactMap { i -> (Int, Double)? in
                guard hasText, !page.cues[i].trigger.isEmpty else { return (i, 0) }
                guard let at = position(of: page.cues[i].trigger, in: words, language: language) else { return nil }
                let distance = abs(at - pos)
                return distance <= near + 1e-9 ? (i, distance) : nil
            }
            guard let nearest = candidates.min(by: { $0.1 < $1.1 }) else { return false }
            page.cues.remove(at: nearest.0)
            return true
        case .addElement(let id):
            guard !markedWrong(id), catalog.info(for: id)?.isAmbience == false, !page.elements.contains(id) else { return false }
            page.elements.append(id)
            return true
        case .removeElement(let id):
            guard page.elements.contains(id) else { return false }
            page.elements.removeAll { $0 == id }
            return true
        case .ambience(let ids, let seconds):
            let known = ids.filter { catalog.info(for: $0)?.isAmbience == true }
            guard !known.isEmpty, Set(known) != Set(page.ambience ?? []) else { return false }
            page.ambience = known
            page.ambienceSeconds = seconds
            return true
        case .unknown:
            return false
        }
    }
}
