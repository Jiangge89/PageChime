import Foundation

/// What happened during one reading, put together while reading: what was
/// heard and when, which sounds played (and whether late), where following
/// the pages turned, lost the page or was corrected by hand, which sounds
/// the parent marked wrong, what was read with nothing playing, and what
/// was said off the page. Kept on this phone only (`ReadingRecordStore`);
/// it's what later improves the book.
struct ReadingRecord: Codable, Identifiable, Equatable {
    /// Something heard, when, and on which page.
    struct Heard: Codable, Equatable {
        /// Seconds since reading started.
        var at: TimeInterval
        var page: Int?
        var text: String
        /// Read from the book's page (nil when there's no page to compare with).
        var fromBook: Bool?
    }

    enum Source: String, Codable, Equatable {
        /// A cue of the book's page.
        case page
        /// A keyword the app knows.
        case keyword
        /// Live analysis (or its cache) of what was read.
        case live
        /// Background for the scene.
        case scene
        /// Turning to a page of pictures only.
        case arrival
        /// The parent's choice in place of a sound marked wrong.
        case replacement
    }

    struct Played: Codable, Equatable {
        var at: TimeInterval
        var page: Int?
        var soundID: String
        var source: Source
        /// The words that set it off, when known.
        var trigger: String?
        /// It had to be downloaded and missed its moment, or failed.
        var late = false
        var failed = false
    }

    struct PageEvent: Codable, Equatable {
        enum Kind: String, Codable { case followed, byHand, lost }
        var at: TimeInterval
        var page: Int
        var kind: Kind
    }

    struct Wrong: Codable, Equatable {
        var at: TimeInterval
        var page: Int?
        var soundID: String
        var trigger: String?
        /// The sound chosen instead; nil for no sound here.
        var replacement: String?
    }

    let id: UUID
    var bookID: UUID?
    var bookTitle: String?
    var mode: ReadingMode
    var language: ReadingLanguage
    let startedAt: Date
    var endedAt: Date?
    var pageCount: Int
    var heard: [Heard] = []
    var played: [Played] = []
    var pageEvents: [PageEvent] = []
    var wrong: [Wrong] = []
    /// What was read while nothing played.
    var quiet: [Heard] = []
    /// What was said off the page (talking about the pictures, making it up).
    var offBook: [Heard] = []
    /// The parent's rating of this reading, 1–5.
    var rating: Int?
    /// Uploaded to improve the book (`BookImprover`); nil while it's only on this phone.
    var sentForImprovement: Date?

    /// Pages reached by following the reading, and by hand.
    var followedTurns: Int { pageEvents.filter { $0.kind == .followed }.count }
    var turnsByHand: Int { pageEvents.filter { $0.kind == .byHand }.count }
}

/// The reading records, one JSON file each in Application Support. Only on
/// this phone; old ones are removed as new ones are saved.
final class ReadingRecordStore {
    static let shared = ReadingRecordStore(directory: FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Readings", isDirectory: true))

    /// Kept for this long, and at most this many.
    static let keepFor: TimeInterval = 30 * 24 * 3600
    static let keepAtMost = 50

    private let directory: URL
    private let fileManager = FileManager.default
    private let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()

    init(directory: URL) {
        self.directory = directory
    }

    /// Newest first.
    func all() -> [ReadingRecord] {
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(ReadingRecord.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
    }

    func save(_ record: ReadingRecord, now: Date = Date()) {
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(record).write(to: url(record.id), options: [.atomic, .completeFileProtection])
        } catch {
            print("ReadingRecordStore: couldn't save \(record.id): \(error)")
        }
        prune(now: now)
    }

    func delete(_ id: UUID) {
        try? fileManager.removeItem(at: url(id))
    }

    /// Records of one book (for when it's deleted).
    func deleteAll(of bookID: UUID) {
        for record in all() where record.bookID == bookID { delete(record.id) }
    }

    func removeAll() {
        try? fileManager.removeItem(at: directory)
    }

    private func prune(now: Date) {
        for (index, record) in all().enumerated()
        where index >= Self.keepAtMost || now.timeIntervalSince(record.startedAt) > Self.keepFor {
            delete(record.id)
        }
    }

    private func url(_ id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).json")
    }
}
