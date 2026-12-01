import Foundation

struct CacheEntry: Codable {
    let trigger: String
    let soundIDs: [String]
    var lastUsed: Date
    /// When the phrase was heard and remembered (older caches: lastUsed).
    var created: Date?
}

/// Phrases heard while reading that live analysis matched to a sound, so
/// the next time they play at once. They're words heard while reading, so
/// they're kept like reading records: on this phone, out of backups, for
/// 30 days at most, and deleted with the reading records.
final class SoundCache {
    static let keptFor: TimeInterval = 30 * 86_400

    private var buckets: [String: [CacheEntry]] = [:]
    private let fileURL: URL
    private let now: () -> Date
    private let maxEntriesPerLanguage = 5_000
    private let saveDelay: TimeInterval = 2
    private let ioQueue = DispatchQueue(label: "com.pagechime.soundcache.io", qos: .utility)
    private var pendingSave: DispatchWorkItem?

    /// Where it's kept unless a test says otherwise: Application Support,
    /// not Documents (where it used to be, backed up with the phone).
    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sound_cache.json")
    }

    init(fileURL: URL? = nil, now: @escaping () -> Date = Date.init) {
        self.fileURL = fileURL ?? Self.defaultURL
        self.now = now
        if fileURL == nil {
            // The old copy in Documents goes; this cache refills as you read.
            let old = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("sound_cache.json")
            try? FileManager.default.removeItem(at: old)
        }
        load()
        if pruneExpired() { scheduleSave() }
    }

    /// Drops phrases heard more than 30 days ago. True if any went.
    @discardableResult
    private func pruneExpired() -> Bool {
        let cutoff = now().addingTimeInterval(-Self.keptFor)
        var removed = false
        for (key, bucket) in buckets {
            let kept = bucket.filter { ($0.created ?? $0.lastUsed) > cutoff }
            if kept.count != bucket.count {
                buckets[key] = kept.isEmpty ? nil : kept
                removed = true
            }
        }
        return removed
    }

    func lookup(text: String, language: ReadingLanguage) -> [String] {
        let normalized = Self.normalize(text, language: language)
        guard !normalized.isEmpty else { return [] }

        if pruneExpired() { scheduleSave() }
        let key = language.rawValue
        guard var bucket = buckets[key] else { return [] }

        var matchedSounds: [String] = []
        var seen = Set<String>()
        let now = self.now()
        var touched = false

        for i in bucket.indices {
            if normalized.contains(bucket[i].trigger) {
                for soundID in bucket[i].soundIDs where !seen.contains(soundID) {
                    matchedSounds.append(soundID)
                    seen.insert(soundID)
                }
                bucket[i].lastUsed = now
                touched = true
            }
        }

        if touched {
            buckets[key] = bucket
            scheduleSave()
        }
        return matchedSounds
    }

    func store(triggers: [LLMSoundMatch], language: ReadingLanguage) {
        let key = language.rawValue
        var bucket = buckets[key] ?? []
        var changed = false
        let now = self.now()

        for match in triggers {
            guard Self.isSpecific(match.trigger, language: language) else { continue }
            let normalized = Self.normalize(match.trigger, language: language)

            if let idx = bucket.firstIndex(where: { $0.trigger == normalized }) {
                if bucket[idx].soundIDs != [match.id] {
                    bucket[idx] = CacheEntry(trigger: normalized, soundIDs: [match.id], lastUsed: now, created: now)
                    changed = true
                }
            } else {
                bucket.append(CacheEntry(trigger: normalized, soundIDs: [match.id], lastUsed: now, created: now))
                changed = true
            }
        }

        if changed {
            if bucket.count > maxEntriesPerLanguage {
                bucket.sort { $0.lastUsed > $1.lastUsed }
                bucket = Array(bucket.prefix(maxEntriesPerLanguage))
            }
            buckets[key] = bucket
            scheduleSave()
        }
    }

    func reset() {
        buckets.removeAll()
        flush()
    }

    var count: Int { buckets.values.reduce(0) { $0 + $1.count } }

    /// Whether a trigger names its sound on its own. A single word like
    /// "howled" was right for "the wolf howled" but would replay the wolf
    /// for "the wind howled", so only phrases (Chinese: three characters or
    /// more) are remembered.
    static func isSpecific(_ trigger: String, language: ReadingLanguage) -> Bool {
        switch language.isCharacterBased {
        case true:
            return normalize(trigger, language: language).count >= 3
        default:
            return trigger.split(whereSeparator: { !$0.isLetter && $0 != "'" }).count >= 2
        }
    }

    static func normalize(_ text: String, language: ReadingLanguage) -> String {
        var result = text
        let remove = CharacterSet.punctuationCharacters
            .union(.whitespaces)
            .union(.newlines)
        result = String(result.unicodeScalars.filter { !remove.contains($0) })
        if language.isChinese {
            // Traditional and Simplified compare the same.
            result = ChineseScript.fold(result)
        } else {
            // Accents and widths too, where the language drops them.
            result = language.folded(result).lowercased()
        }
        return result
    }

    // MARK: - Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([String: [CacheEntry]].self, from: data) else { return }
        buckets = decoded
    }

    /// Coalesces writes: usage timestamps change on every hit, so saving
    /// immediately would encode and write the whole cache on the main thread.
    private func scheduleSave() {
        guard pendingSave == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            self?.pendingSave = nil
            self?.flush()
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    /// Writes the current state in the background.
    func flush() {
        pendingSave?.cancel()
        pendingSave = nil
        let snapshot = buckets
        let url = fileURL
        ioQueue.async {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: [.atomic, .completeFileProtection])
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var excluded = url
            try? excluded.setResourceValues(values)
        }
    }
}
