import Foundation

// Post-reading improvement (docs/book-centered-design.md, section 5): with
// the family's consent, a book's readings go to the server when they call for
// it, are analyzed there in a batch, and the book comes back with a better
// sound plan and a new version number. The server decides when (rule 5.4,
// backend/src/improve.ts); the phone sends it counts first, and the readings
// only when it says yes.

/// What the last improvement changed in a book's plan.
struct PlanChanges: Codable, Equatable {
    /// Pages whose plan changed.
    var pages: Int
    var added: Int
    var removed: Int
}

/// The family's choices, asked once on the summary page after a reading and
/// changeable in Settings.
struct ImprovementSettings: Codable, Equatable {
    /// The longest the uploaded words wait for their improvement. They're
    /// deleted as soon as it's done; there's no "keep" (they're the book's
    /// words and the family's voices).
    enum Retention: String, Codable, CaseIterable, Identifiable {
        case sevenDays = "7d"
        case thirtyDays = "30d"

        var id: String { rawValue }

        func label(_ copy: Copy) -> String {
            switch self {
            case .sevenDays: return String(localized: "7 days")
            case .thirtyDays: return String(localized: "30 days")
            }
        }

        /// "forever", from before it was removed, becomes the longest left,
        /// so the rest of the family's choices aren't lost with it.
        init(from decoder: Decoder) throws {
            let value = try decoder.singleValueContainer().decode(String.self)
            self = Retention(rawValue: value) ?? .thirtyDays
        }
    }

    /// The family answered (either way); the summary page doesn't ask again.
    var asked = false
    var enabled = false
    /// Readings from before this aren't sent: they were recorded without consent.
    var enabledAt: Date?
    /// How long the server keeps the words heard. The shortest by default:
    /// what's heard may include a child's voice and name.
    var retention: Retention = .sevenDays
    /// Improved sounds join the book's shared plan (by ISBN): only which
    /// sounds go where, as hashes.
    var share = true

    static let defaultsKey = "improvementSettings"

    static func load(from defaults: UserDefaults) -> ImprovementSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(ImprovementSettings.self, from: data) else { return ImprovementSettings() }
        return settings
    }

    func save(to defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.defaultsKey) }
    }
}

/// One reading in counts only: what the server's rule looks at.
struct ReadingSignals: Codable, Equatable {
    /// Marked wrong, with another sound or none chosen.
    var wrong: Int
    var rating: Int?
    /// Sounds the book's plan lacked, found by live analysis instead.
    var missed: Int
    /// Played late, or not at all.
    var late: Int
    /// Page following lost, or the page turned by hand.
    var lost: Int
    /// Sounds that should have played.
    var expected: Int
}

extension ReadingRecord {
    var signals: ReadingSignals {
        let sounds = played.filter { [.page, .keyword, .live, .arrival].contains($0.source) }
        return ReadingSignals(
            wrong: wrong.count,
            rating: rating,
            missed: mode == .noBook ? 0 : sounds.filter { $0.source == .live }.count,
            late: played.filter { $0.late || $0.failed }.count,
            lost: pageEvents.filter { $0.kind == .lost || $0.kind == .byHand }.count,
            expected: sounds.count
        )
    }
}

/// A book's improved plan from the server: like a shared plan, pages are
/// fingerprints and trigger phrases are hashes, found again in this phone's
/// copy of the text (or in what's heard, for a page without its text).
struct ImprovedPlan: Decodable, Equatable {
    let version: Int
    let changes: PlanChanges?
    let pages: [SharedBookPlan.Page]

    /// The book with this plan. A book known only by its cover gets pages,
    /// so it's followed and cued page by page from now on.
    func apply(to stored: StoredBook, catalog: SoundCatalogProviding) -> StoredBook {
        var book = stored
        let language = stored.language
        let known = { (id: String) in catalog.info(for: id) != nil }
        func fill(_ page: inout BookPage, from shared: SharedBookPlan.Page) {
            if page.text.count >= 3 {
                page.cues = SharedBookPlan.cues(of: shared, in: page.text, language: language).compactMap { match in
                    guard let info = catalog.info(for: match.id) else { return nil }
                    return BookPage.Cue(soundID: match.id, trigger: match.trigger, isAmbience: info.isAmbience, type: info.type)
                }
            } else {
                if page.fingerprint == nil, !shared.fingerprint.isEmpty { page.fingerprint = shared.fingerprint }
                page.cues = shared.cues.compactMap { cue in
                    guard let info = catalog.info(for: cue.id) else { return nil }
                    return BookPage.Cue(soundID: cue.id, trigger: "", isAmbience: info.isAmbience, type: info.type,
                                        triggerHash: cue.hash, triggerLength: cue.len)
                }
            }
            page.ambience = shared.ambience?.filter { catalog.info(for: $0)?.isAmbience == true }
            page.ambienceSeconds = shared.ambienceSeconds
            page.elements = shared.elements.filter { known($0) && catalog.info(for: $0)?.isAmbience == false }
            page.arrival = page.hasWords ? nil : shared.arrival.flatMap { known($0) ? $0 : nil }
            page.upcoming = shared.upcoming.filter(known)
            page.status = .ready
        }
        if book.pages.isEmpty {
            book.pages = pages.sorted { $0.position < $1.position }.enumerated().map { index, shared in
                var page = BookPage(number: index + 1, status: .ready)
                fill(&page, from: shared)
                return page
            }
        } else {
            let byPosition = Dictionary(pages.map { ($0.position, $0) }, uniquingKeysWith: { first, _ in first })
            for index in book.pages.indices {
                guard let shared = byPosition[book.pages[index].number] else { continue }
                fill(&book.pages[index], from: shared)
            }
        }
        book.planVersion = version
        book.awaitingImprovement = false
        book.improvementChanges = changes
        return book
    }
}

/// The server's answer to "should this book be improved now?".
struct ImprovementDecision: Equatable {
    var improve: Bool
    /// "feedback", "rating" or "problems".
    var reason: String?
    /// The automatic check held, but the book had its improvements for the month.
    var capped: Bool
    /// It would be improved, but the free plan's improvements that aren't
    /// shared are used up this month (2 per book, 5 in all, from the server).
    var freeLimit = false
}

enum UploadOutcome: Equatable {
    /// Waiting for the next batch.
    case queued
    /// The server didn't take it: the readings stay on the phone and add up.
    case kept
    /// Kept, because the free plan's improvements that aren't shared are
    /// used up this month: the readings wait, and the app offers Plus.
    case freeLimit
}

/// The improvement endpoints of the PageChime API.
protocol ImprovementClient {
    func check(_ book: StoredBook, readings: [ReadingRecord], share: Bool) async throws -> ImprovementDecision
    func upload(_ book: StoredBook, readings: [ReadingRecord], retention: ImprovementSettings.Retention, share: Bool) async throws -> UploadOutcome
    /// Nil until the book has been improved.
    func plan(of bookID: UUID) async throws -> ImprovedPlan?
    func deleteBook(_ bookID: UUID) async throws
    func changeRetention(_ retention: ImprovementSettings.Retention) async throws
    func forgetUploads() async throws
    /// The book's shared plan with other families' edits since `since`, and
    /// the credits (SharedImprovements.swift). Nil if nobody shared it.
    func sharedPlan(isbn: String, language: ReadingLanguage, since: Int) async throws -> SharedBookPlan?
    /// The sharing switch: off withdraws this phone's votes not yet accepted.
    func setSharing(_ share: Bool) async throws
}

extension ImprovementClient {
    func sharedPlan(isbn: String, language: ReadingLanguage, since: Int) async throws -> SharedBookPlan? { nil }
    func setSharing(_ share: Bool) async throws {}
}

/// What's uploaded: the book's pages and plan, and each reading as recorded.
enum ImprovementPayload {
    static func bookRef(_ book: StoredBook) -> [String: Any] {
        var ref: [String: Any] = ["id": book.id.uuidString, "language": book.language.rawValue]
        if let isbn = book.isbn { ref["isbn"] = isbn }
        return ref
    }

    static func book(_ book: StoredBook) -> [String: Any] {
        var body = bookRef(book)
        body["title"] = book.title
        body["planVersion"] = book.planVersion ?? 1
        body["pages"] = book.pages.map { page -> [String: Any] in
            var json: [String: Any] = [
                "number": page.number,
                "text": page.text,
                "cues": page.cues.filter { !$0.trigger.isEmpty }.map { ["id": $0.soundID, "trigger": $0.trigger] },
                "elements": page.elements,
                "upcoming": page.upcoming,
            ]
            let hashed = page.cues.compactMap { cue -> [String: Any]? in
                guard cue.trigger.isEmpty, let hash = cue.triggerHash, let length = cue.triggerLength else { return nil }
                // Where on the page isn't kept on the phone; the middle is a fair guess.
                return ["id": cue.soundID, "hash": hash, "len": length, "pos": 0.5]
            }
            if !hashed.isEmpty { json["hashedCues"] = hashed }
            if page.text.count < 3, let print = page.fingerprint, !print.isEmpty { json["fingerprint"] = print }
            if let ambience = page.ambience { json["ambience"] = ambience }
            if let seconds = page.ambienceSeconds { json["ambienceSeconds"] = seconds }
            if let arrival = page.arrival { json["arrival"] = arrival }
            return json
        }
        return body
    }

    static func reading(_ record: ReadingRecord) -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var json = (try? encoder.encode(record)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        // The server works from what was heard and played; these are in it already.
        for key in ["quiet", "offBook", "bookTitle", "sentForImprovement"] { json[key] = nil }
        json["signals"] = signals(record.signals)
        return json
    }

    static func signals(_ signals: ReadingSignals) -> [String: Any] {
        var json: [String: Any] = [
            "wrong": signals.wrong, "missed": signals.missed, "late": signals.late, "lost": signals.lost, "expected": signals.expected,
        ]
        if let rating = signals.rating { json["rating"] = rating }
        return json
    }
}

struct BackendImprovementClient: ImprovementClient {
    let backend: Backend

    func check(_ book: StoredBook, readings: [ReadingRecord], share: Bool) async throws -> ImprovementDecision {
        let body: [String: Any] = [
            "book": ImprovementPayload.bookRef(book),
            "readings": readings.map { ["id": $0.id.uuidString, "signals": ImprovementPayload.signals($0.signals)] },
            // Shared improvements of a book with a barcode aren't limited on the free plan.
            "share": share,
        ]
        let (status, json) = try await backend.authorized { try await backend.api.post("/v1/improve/check", body: body, bearer: $0) }
        guard status == 200 else { throw BackendError.http(status) }
        return ImprovementDecision(
            improve: json["improve"] as? Bool ?? false, reason: json["reason"] as? String, capped: json["capped"] as? Bool ?? false,
            freeLimit: json["freeLimit"] is [String: Any]
        )
    }

    func upload(_ book: StoredBook, readings: [ReadingRecord], retention: ImprovementSettings.Retention, share: Bool) async throws -> UploadOutcome {
        let body: [String: Any] = [
            "book": ImprovementPayload.book(book),
            "readings": readings.map(ImprovementPayload.reading),
            "retention": retention.rawValue,
            "share": share,
        ]
        // The book's text and the readings: the slower session.
        let (status, json) = try await backend.authorized { try await backend.pages.post("/v1/improve/upload", body: body, bearer: $0) }
        guard status == 200 else { throw BackendError.http(status) }
        if json["status"] as? String == "queued" { return .queued }
        return json["freeLimit"] is [String: Any] ? .freeLimit : .kept
    }

    func plan(of bookID: UUID) async throws -> ImprovedPlan? {
        let (status, result) = try await backend.authorized { try await backend.api.get("/v1/improve/books/\(bookID.uuidString)", bearer: $0) }
        if status == 404 { return nil }
        guard status == 200 else { throw BackendError.http(status) }
        return try JSONDecoder().decode(ImprovedPlan.self, from: result.data)
    }

    func deleteBook(_ bookID: UUID) async throws {
        let (status, _) = try await backend.authorized { try await backend.api.delete("/v1/improve/books/\(bookID.uuidString)", bearer: $0) }
        guard status == 200 || status == 404 else { throw BackendError.http(status) }
    }

    func changeRetention(_ retention: ImprovementSettings.Retention) async throws {
        let (status, _) = try await backend.authorized {
            try await backend.api.post("/v1/improve/retention", body: ["retention": retention.rawValue], bearer: $0)
        }
        guard status == 200 || status == 404 else { throw BackendError.http(status) }
    }

    func forgetUploads() async throws {
        let (status, _) = try await backend.authorized { try await backend.api.post("/v1/improve/forget", bearer: $0) }
        guard status == 200 || status == 404 else { throw BackendError.http(status) }
    }

    func sharedPlan(isbn: String, language: ReadingLanguage, since: Int) async throws -> SharedBookPlan? {
        guard ISBN.isValid(isbn) else { return nil }
        let (status, result) = try await backend.authorized {
            try await backend.api.get("/v1/books/\(isbn)?language=\(language.rawValue)&since=\(since)", bearer: $0)
        }
        if status == 404 { return nil }
        guard status == 200 else { throw BackendError.http(status) }
        return try JSONDecoder().decode(SharedBookPlan.self, from: result.data)
    }

    func setSharing(_ share: Bool) async throws {
        let (status, _) = try await backend.authorized { try await backend.api.post("/v1/improve/share", body: ["share": share], bearer: $0) }
        guard status == 200 || status == 404 else { throw BackendError.http(status) }
    }
}

extension BackendHTTP {
    func delete(_ path: String, bearer: String?) async throws -> (Int, [String: Any]) {
        var request = URLRequest(url: baseURL.appendingPathComponent(path))
        request.httpMethod = "DELETE"
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        return (http.statusCode, (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:])
    }
}

/// Sends books for improvement when their readings call for it, and brings
/// the improved plans back onto the shelf.
@MainActor
final class BookImprover: ObservableObject {
    static let shared = BookImprover(
        client: Backend.shared.map { BackendImprovementClient(backend: $0) },
        books: .shared, records: .shared, catalog: SoundLibrary.shared
    )

    @Published private(set) var settings: ImprovementSettings

    private let client: ImprovementClient?
    private let books: BookStore
    private let records: ReadingRecordStore
    private let catalog: SoundCatalogProviding
    private let defaults: UserDefaults
    private let now: () -> Date
    private var processing = false

    /// At most this many readings go in one upload (the server takes five).
    static let maxReadings = 5

    init(
        client: ImprovementClient?, books: BookStore, records: ReadingRecordStore, catalog: SoundCatalogProviding,
        defaults: UserDefaults = .standard, now: @escaping () -> Date = Date.init
    ) {
        self.client = client
        self.books = books
        self.records = records
        self.catalog = catalog
        self.defaults = defaults
        self.now = now
        settings = ImprovementSettings.load(from: defaults)
    }

    /// There's a server to improve books on.
    var isAvailable: Bool { client != nil }

    /// The summary page asks after a reading of a book on the shelf.
    func shouldAsk(after record: ReadingRecord?) -> Bool {
        guard isAvailable, !settings.asked, let record, record.mode != .noBook, let id = record.bookID else { return false }
        return books.book(id) != nil
    }

    /// The family's answer on the summary page (or a change in Settings).
    /// On the summary page, `including` is the reading just finished: the
    /// sheet offers to make that book better, so it counts too.
    func answer(enable: Bool, retention: ImprovementSettings.Retention, share: Bool, including reading: ReadingRecord? = nil) {
        var changed = settings
        changed.asked = true
        let sharingChanged = changed.share != share
        changed.share = share
        let retentionChanged = changed.retention != retention
        changed.retention = retention
        if enable, !changed.enabled { changed.enabledAt = min(now(), reading?.startedAt ?? .distantFuture) }
        changed.enabled = enable
        update(changed)
        if retentionChanged, client != nil {
            defaults.set(true, forKey: Self.retentionUnsentKey)
            Task { await sendRetention() }
        }
        // Off: improvements still waiting aren't shared, and votes not yet
        // accepted are withdrawn. On: improvements still waiting are.
        if sharingChanged {
            defaults.set(true, forKey: Self.sharingUnsentKey)
            Task { await sendSharing() }
        }
    }

    /// The sharing switch changed and the server doesn't know yet (offline).
    static let sharingUnsentKey = "improvementSharingUnsent"

    /// How long uploads are kept changed and the server doesn't know yet.
    static let retentionUnsentKey = "improvementRetentionUnsent"
    /// Books deleted here whose uploads and plan the server still has.
    static let deletedUnsentKey = "improvementDeletedUnsent"

    /// Tells the server how long to keep uploads; tried again like sharing.
    func sendRetention() async {
        guard let client, defaults.bool(forKey: Self.retentionUnsentKey) else { return }
        do {
            try await client.changeRetention(settings.retention)
            defaults.removeObject(forKey: Self.retentionUnsentKey)
        } catch {
            print("BookImprover: retention not sent: \(error)")
        }
    }

    /// Tells the server about books deleted here; tried again like sharing.
    func sendDeletions() async {
        guard let client else { return }
        for id in defaults.stringArray(forKey: Self.deletedUnsentKey) ?? [] {
            guard let bookID = UUID(uuidString: id) else { continue }
            do {
                try await client.deleteBook(bookID)
                let left = (defaults.stringArray(forKey: Self.deletedUnsentKey) ?? []).filter { $0 != id }
                defaults.set(left, forKey: Self.deletedUnsentKey)
            } catch {
                print("BookImprover: deleted book not sent: \(error)")
                return
            }
        }
    }

    /// Tells the server the sharing switch; tried again after the next
    /// reading or launch if it can't be reached.
    func sendSharing() async {
        guard let client, defaults.bool(forKey: Self.sharingUnsentKey) else { return }
        do {
            try await client.setSharing(settings.share)
            defaults.removeObject(forKey: Self.sharingUnsentKey)
        } catch {
            print("BookImprover: sharing switch not sent: \(error)")
        }
    }

    func setEnabled(_ enabled: Bool) { answer(enable: enabled, retention: settings.retention, share: settings.share) }
    func setRetention(_ retention: ImprovementSettings.Retention) { answer(enable: settings.enabled, retention: retention, share: settings.share) }
    func setShare(_ share: Bool) { answer(enable: settings.enabled, retention: settings.retention, share: share) }

    private func update(_ changed: ImprovementSettings) {
        settings = changed
        changed.save(to: defaults)
    }

    /// Readings of the book still only on this phone, oldest first.
    func pendingReadings(of bookID: UUID) -> [ReadingRecord] {
        guard settings.enabled, let since = settings.enabledAt else { return [] }
        return records.all()
            .filter { $0.bookID == bookID && $0.mode != .noBook && $0.endedAt != nil && $0.sentForImprovement == nil && $0.startedAt >= since }
            .sorted { $0.startedAt < $1.startedAt }
    }

    /// After a reading (and at launch, for any left over): each book with
    /// readings still on the phone is checked, and uploaded if the server
    /// says it needs improving. Nothing else leaves the phone.
    @discardableResult
    func processPending() async -> [UUID: UploadOutcome] {
        await sendSharing()
        await sendRetention()
        await sendDeletions()
        guard let client, settings.enabled, !processing else { return [:] }
        processing = true
        defer { processing = false }
        var outcomes: [UUID: UploadOutcome] = [:]
        let bookIDs = Set(records.all().compactMap(\.bookID))
        for id in bookIDs {
            let pending = pendingReadings(of: id)
            guard !pending.isEmpty, let book = books.book(id) else { continue }
            do {
                let decision = try await client.check(book, readings: pending, share: settings.share)
                guard decision.improve else {
                    outcomes[id] = decision.freeLimit ? .freeLimit : .kept
                    continue
                }
                let sent = Array(pending.suffix(Self.maxReadings))
                let outcome = try await client.upload(book, readings: sent, retention: settings.retention, share: settings.share)
                outcomes[id] = outcome
                guard outcome == .queued else { continue }
                let time = now()
                // Older readings left out of the upload count as sent too:
                // their problems were in the check that sent this one.
                for var record in pending {
                    record.sentForImprovement = time
                    records.save(record, now: time)
                }
                if var latest = books.book(id) {
                    latest.awaitingImprovement = true
                    books.save(latest)
                }
            } catch {
                print("BookImprover: \(id) not sent: \(error)")
            }
        }
        return outcomes
    }

    /// After a reading whose book couldn't be improved because the free
    /// plan's improvements are used up: offer Plus, at most once a day so
    /// it doesn't come up after every reading.
    func shouldOfferSubscription(after outcomes: [UUID: UploadOutcome]) -> Bool {
        guard outcomes.values.contains(.freeLimit) else { return false }
        let today = now()
        if let last = defaults.object(forKey: Self.subscriptionOfferedKey) as? Date, Calendar.current.isDate(last, inSameDayAs: today) {
            return false
        }
        defaults.set(today, forKey: Self.subscriptionOfferedKey)
        return true
    }

    static let subscriptionOfferedKey = "improvementSubscriptionOffered"

    /// When the book opens: its own improved plan if one is due, then other
    /// families' improvements to its shared plan; true when the book on the
    /// shelf changed. (The open book is reloaded only if it isn't being read.)
    @discardableResult
    func refresh(_ bookID: UUID) async -> Bool {
        let own = await refreshOwn(bookID)
        let shared = await refreshShared(bookID)
        return own || shared
    }

    /// Other families' edits to the book's shared plan since this book last
    /// caught up, and the credits. Only for a book with a barcode.
    @discardableResult
    func refreshShared(_ bookID: UUID) async -> Bool {
        guard let client, let book = books.book(bookID), let isbn = book.isbn else { return false }
        guard let plan = try? await client.sharedPlan(isbn: isbn, language: book.language, since: book.sharedImprovements?.version ?? 0),
              let latest = books.book(bookID) else { return false }
        let updated = plan.applyChanges(to: latest, catalog: catalog)
        guard updated != latest else { return false }
        books.save(updated)
        return true
    }

    /// The book's own improved plan, if one is due.
    @discardableResult
    func refreshOwn(_ bookID: UUID) async -> Bool {
        guard let client, let book = books.book(bookID), book.awaitingImprovement == true else { return false }
        guard let plan = try? await client.plan(of: bookID), plan.version > (book.planVersion ?? 1) else { return false }
        // The book may have changed while waiting (retaken pages).
        guard let latest = books.book(bookID) else { return false }
        books.save(plan.apply(to: latest, catalog: catalog))
        return true
    }

    /// Every book waiting for its improved plan; true if any changed.
    @discardableResult
    func refreshAll() async -> Bool {
        var changed = false
        for book in books.all() where book.awaitingImprovement == true {
            if await refreshOwn(book.id) { changed = true }
        }
        return changed
    }

    /// The book was removed from the shelf: the server forgets it too.
    func bookDeleted(_ bookID: UUID, wasSent: Bool) {
        guard wasSent, client != nil else { return }
        defaults.set((defaults.stringArray(forKey: Self.deletedUnsentKey) ?? []) + [bookID.uuidString], forKey: Self.deletedUnsentKey)
        Task { await sendDeletions() }
    }

    /// Deletes every reading uploaded from this phone. Improved plans stay:
    /// they hold no text.
    func forgetUploads() async -> Bool {
        guard let client else { return false }
        do {
            try await client.forgetUploads()
            return true
        } catch {
            return false
        }
    }
}
