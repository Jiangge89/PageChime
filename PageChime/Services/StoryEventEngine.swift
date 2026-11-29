import Foundation

final class StoryEventEngine {
    private let triggers: [TriggerEntry]
    private var cooldowns: [String: Date] = [:]
    private let cooldownInterval: TimeInterval = 3

    var currentTime: () -> Date = { Date() }

    /// Each language's keywords and exclude patterns, lowercased (Chinese:
    /// folded to Simplified), by trigger.
    private var prepared: [ReadingLanguage: [(keywords: [String], excludes: [String])]] = [:]

    init(triggers: [TriggerEntry] = TriggerLibrary.keywordTriggers) {
        self.triggers = triggers
    }

    private func words(for language: ReadingLanguage) -> [(keywords: [String], excludes: [String])] {
        if let words = prepared[language] { return words }
        let words = triggers.map { trigger in
            (trigger.keywords(for: language).map { Self.comparable($0, language) },
             trigger.excludes(for: language).map { Self.comparable($0, language) })
        }
        prepared[language] = words
        return words
    }

    /// Lowercased; Chinese folded to Simplified, so Traditional and
    /// Simplified text match the same keywords; accents dropped where the
    /// language does that. Positions stay the same: each folding is one
    /// character for one.
    private static func comparable(_ text: String, _ language: ReadingLanguage) -> String {
        if language.isChinese { return ChineseScript.fold(text.lowercased()) }
        return language.profile.foldsAccents ? Accents.strip(text.lowercased()) : text.lowercased()
    }

    func analyze(text: String, language: ReadingLanguage) -> [StoryEvent] {
        let lower = Self.comparable(text, language)
        let now = currentTime()
        var events: [StoryEvent] = []
        var seenSounds: Set<String> = []

        for (trigger, words) in zip(triggers, words(for: language)) {
            guard !seenSounds.contains(trigger.soundID) else { continue }
            let (keywords, excludes) = words
            guard !keywords.isEmpty else { continue }

            var matched = false
            for keyword in keywords {
                if let range = firstMatch(of: keyword, in: lower, excludes: excludes, language: language) {
                    if isNegated(at: range, in: lower, language: language) {
                        continue
                    }
                    matched = true
                    break
                }
            }

            guard matched else { continue }

            if let lastFired = cooldowns[trigger.soundID],
               now.timeIntervalSince(lastFired) < cooldownInterval {
                continue
            }

            events.append(StoryEvent(
                id: UUID(),
                type: trigger.eventType,
                entity: trigger.entity,
                soundID: trigger.soundID,
                intensity: trigger.intensity,
                delayMilliseconds: 0,
                cooldownSeconds: cooldownInterval,
                sourceText: text
            ))
            seenSounds.insert(trigger.soundID)
            cooldowns[trigger.soundID] = now
        }

        return events
    }

    func reset() {
        cooldowns.removeAll()
    }

    /// A keyword found in the text: the sound it sets off and where the
    /// keyword ends (in characters from the start of the text).
    struct Match {
        let soundID: String
        let end: Int
    }

    /// Every non-negated keyword occurrence, in text order. Unlike
    /// `analyze`, there's no cooldown: the caller tracks which occurrences
    /// it already played.
    /// While recognition is still adding words (`settled` false), a keyword
    /// at the very end that could be the start of an excluded word ("猫"
    /// before "猫头鹰") is held back; call again with `settled` once the
    /// words stop to play it if nothing followed.
    func matches(in text: String, language: ReadingLanguage, settled: Bool = true) -> [Match] {
        let lower = Self.comparable(text, language)
        var found: [(match: Match, start: Int)] = []
        for (trigger, (keywords, excludes)) in zip(triggers, words(for: language)) where !keywords.isEmpty {
            var ends = Set<Int>()
            for keyword in keywords {
                for range in allMatches(of: keyword, in: lower, excludes: excludes, language: language, settled: settled)
                where !isNegated(at: range, in: lower, language: language) {
                    let end = lower.distance(from: lower.startIndex, to: range.upperBound)
                    // "dog" and "doggy" style overlaps count once.
                    guard ends.insert(end).inserted else { continue }
                    found.append((Match(soundID: trigger.soundID, end: end), lower.distance(from: lower.startIndex, to: range.lowerBound)))
                }
            }
        }
        return found.sorted { $0.start < $1.start }.map(\.match)
    }

    // MARK: - Keyword Matching

    private func firstMatch(
        of keyword: String, in text: String, excludes: [String], language: ReadingLanguage
    ) -> Range<String.Index>? {
        allMatches(of: keyword, in: text, excludes: excludes, language: language, limit: 1).first
    }

    /// Occurrences of `keyword` that aren't inside an exclude pattern.
    /// English keywords must start at a word boundary, so "then" doesn't
    /// match "hen", and may only be followed by an ending such as "s" or
    /// "ed", so "cows" and "knocked" match but "window" (wind), "planet"
    /// (plane) and "rainbow" (rain) don't.
    private func allMatches(
        of keyword: String, in text: String, excludes: [String], language: ReadingLanguage,
        settled: Bool = true, limit: Int = .max
    ) -> [Range<String.Index>] {
        var results: [Range<String.Index>] = []
        var excludedRanges: [Range<String.Index>] = []
        for exclude in excludes {
            var searchStart = text.startIndex
            while searchStart < text.endIndex,
                  let range = text.range(of: exclude, range: searchStart..<text.endIndex) {
                excludedRanges.append(range)
                searchStart = range.upperBound
            }
            // Text still being heard may become the excluded word: "猫" or
            // "猫头" could be the start of "猫头鹰" (an owl, not a cat), so
            // wait for the next words before deciding.
            guard !settled else { continue }
            for length in stride(from: exclude.count - 1, through: 1, by: -1) {
                let heard = String(exclude.prefix(length))
                guard text.hasSuffix(heard) else { continue }
                if heard.contains(keyword) {
                    excludedRanges.append(text.index(text.endIndex, offsetBy: -length)..<text.endIndex)
                }
                break
            }
        }

        var searchStart = text.startIndex
        while searchStart < text.endIndex,
              let range = text.range(of: keyword, range: searchStart..<text.endIndex) {
            let isExcluded = excludedRanges.contains { excludeRange in
                range.lowerBound >= excludeRange.lowerBound && range.upperBound <= excludeRange.upperBound
            }
            if !isExcluded, language.isCharacterBased
                || (startsWord(range, in: text) && (language.profile.keywordsTakeAnyEnding || endsWord(range, keyword: keyword, in: text))) {
                results.append(range)
                if results.count >= limit { break }
            }
            searchStart = text.index(after: range.lowerBound)
        }
        return results
    }

    private func startsWord(_ range: Range<String.Index>, in text: String) -> Bool {
        guard range.lowerBound > text.startIndex else { return true }
        return !text[text.index(before: range.lowerBound)].isLetter
    }

    private static let endings: Set<String> = ["", "s", "es", "ed", "ing", "'s", "’s"]

    /// Whether the rest of the word after the keyword is an inflection:
    /// "s", "es", "ed", "ing", a possessive, "d" after an "e" ("giggled"),
    /// or a doubled last letter before "ed"/"ing" ("slammed").
    private func endsWord(_ range: Range<String.Index>, keyword: String, in text: String) -> Bool {
        guard let last = keyword.last, last.isLetter else { return true } // e.g. "ran "
        let rest = String(text[range.upperBound...].prefix { $0.isLetter || $0 == "'" || $0 == "’" })
        if Self.endings.contains(rest) { return true }
        if last == "e", rest == "d" { return true }
        if rest.first == last, Self.endings.contains(String(rest.dropFirst())), rest.count > 2 { return true }
        return false
    }

    // MARK: - Negation Detection

    private func isNegated(at keyRange: Range<String.Index>, in text: String, language: ReadingLanguage) -> Bool {
        let profile = language.profile
        let start = text.index(keyRange.lowerBound, offsetBy: -profile.negationWindow, limitedBy: text.startIndex) ?? text.startIndex
        let prefix = String(text[start..<keyRange.lowerBound])
        guard profile.negationsStartWords else { return profile.negations.contains { prefix.contains($0) } }
        // What comes before the window counts as a word start only if it isn't a letter.
        let before = start > text.startIndex && text[text.index(before: start)].isLetter ? "a" : " "
        let padded = Array(before + prefix)
        return profile.negations.contains { negation in
            let word = Array(negation)
            guard padded.count > word.count else { return false }
            return (1...(padded.count - word.count)).contains { index in
                !padded[index - 1].isLetter && Array(padded[index..<index + word.count]) == word
            }
        }
    }
}
