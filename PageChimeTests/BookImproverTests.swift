import XCTest
@testable import PageChime

/// The server answering as told, and remembering what was sent.
final class FakeImprovementClient: ImprovementClient {
    var decision = ImprovementDecision(improve: false, reason: nil, capped: false)
    var outcome = UploadOutcome.queued
    var plans: [UUID: ImprovedPlan] = [:]
    var failing = false
    private(set) var checked: [[UUID]] = []
    private(set) var checkedShare: [Bool] = []
    private(set) var uploaded: [(book: StoredBook, readings: [UUID], retention: ImprovementSettings.Retention, share: Bool)] = []
    private(set) var deleted: [UUID] = []
    private(set) var retentions: [ImprovementSettings.Retention] = []

    func check(_ book: StoredBook, readings: [ReadingRecord], share: Bool) async throws -> ImprovementDecision {
        if failing { throw BackendError.http(503) }
        checked.append(readings.map(\.id))
        checkedShare.append(share)
        return decision
    }

    func upload(_ book: StoredBook, readings: [ReadingRecord], retention: ImprovementSettings.Retention, share: Bool) async throws -> UploadOutcome {
        uploaded.append((book, readings.map(\.id), retention, share))
        return outcome
    }

    func plan(of bookID: UUID) async throws -> ImprovedPlan? { plans[bookID] }
    /// The server can't be reached (offline).
    var offline = false
    func deleteBook(_ bookID: UUID) async throws {
        if offline { throw URLError(.notConnectedToInternet) }
        deleted.append(bookID)
    }
    func changeRetention(_ retention: ImprovementSettings.Retention) async throws {
        if offline { throw URLError(.notConnectedToInternet) }
        retentions.append(retention)
    }
    func forgetUploads() async throws {}

    var shared: [String: SharedBookPlan] = [:]
    private(set) var sharedAsked: [(isbn: String, since: Int)] = []
    private(set) var sharing: [Bool] = []
    func sharedPlan(isbn: String, language: ReadingLanguage, since: Int) async throws -> SharedBookPlan? {
        sharedAsked.append((isbn, since))
        return shared[isbn]
    }
    func setSharing(_ share: Bool) async throws {
        if failing { throw BackendError.http(503) }
        sharing.append(share)
    }
}

@MainActor
final class BookImproverTests: XCTestCase {
    private var directory: URL!
    private var books: BookStore!
    private var records: ReadingRecordStore!
    private var defaults: UserDefaults!
    private var defaultsName: String!
    private var client: FakeImprovementClient!
    private var clock = Date(timeIntervalSince1970: 1_800_000_000)

    // Original text, written for these tests.
    private let page1 = "Pip the puppy ran into the garden. The dog barked at a little frog by the pond."
    private let page2 = "Then the rain came down and thunder rolled over the hill."

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BookImprover-\(UUID().uuidString)")
        books = BookStore(directory: directory.appendingPathComponent("Books"))
        records = ReadingRecordStore(directory: directory.appendingPathComponent("Readings"))
        defaultsName = "BookImproverTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsName)
        client = FakeImprovementClient()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: defaultsName)
    }

    private func improver(client: ImprovementClient? = nil) -> BookImprover {
        BookImprover(client: client ?? self.client, books: books, records: records, catalog: BundledSoundCatalog.shared,
                     defaults: defaults, now: { [unowned self] in clock })
    }

    private func book() -> StoredBook {
        var first = BookPage(number: 1, text: page1, status: .ready)
        first.cues = [BookPage.Cue(soundID: "dog_bark", trigger: "the dog barked", isAmbience: false, type: .animal)]
        var second = BookPage(number: 2, text: page2, status: .ready)
        second.cues = [BookPage.Cue(soundID: "thunder", trigger: "thunder rolled", isAmbience: false, type: .weather)]
        let book = StoredBook(id: UUID(), title: "Pip", language: .english, createdAt: clock, pages: [first, second], isbn: "9780000000002")
        books.save(book)
        return book
    }

    private func reading(of book: StoredBook?, at offset: TimeInterval, mode: ReadingMode = .wholeBook, rating: Int? = nil) -> ReadingRecord {
        var record = ReadingRecord(id: UUID(), bookID: book?.id, bookTitle: book?.title, mode: mode, language: .english,
                                   startedAt: clock.addingTimeInterval(offset), pageCount: 2)
        record.endedAt = record.startedAt.addingTimeInterval(300)
        record.rating = rating
        record.heard = [.init(at: 2, page: 1, text: "the dog barked at a little frog", fromBook: true)]
        record.played = [
            .init(at: 2.5, page: 1, soundID: "dog_bark", source: .page, trigger: "the dog barked"),
            .init(at: 3.1, page: 1, soundID: "frog_croak", source: .live, trigger: "a little frog", late: true),
            .init(at: 3.2, page: 1, soundID: "farm_ambience", source: .scene),
        ]
        records.save(record, now: record.startedAt)
        return record
    }

    // MARK: - Counts

    func testSignalsCountWhatTheRuleLooksAt() {
        var record = ReadingRecord(id: UUID(), bookID: UUID(), mode: .wholeBook, language: .english, startedAt: clock, pageCount: 3)
        record.played = [
            .init(at: 1, page: 1, soundID: "dog_bark", source: .page),
            .init(at: 2, page: 1, soundID: "frog_croak", source: .live, late: true),
            .init(at: 3, page: 2, soundID: "thunder", source: .keyword, failed: true),
            .init(at: 4, page: 2, soundID: "storm", source: .replacement),
            .init(at: 5, page: 2, soundID: "rain_light", source: .scene),
            .init(at: 6, page: 3, soundID: "bell", source: .arrival),
        ]
        record.wrong = [.init(at: 3.5, page: 2, soundID: "thunder", trigger: "thunder", replacement: "storm")]
        record.pageEvents = [.init(at: 1, page: 2, kind: .followed), .init(at: 2, page: 3, kind: .lost), .init(at: 3, page: 3, kind: .byHand)]
        record.rating = 2
        XCTAssertEqual(record.signals, ReadingSignals(wrong: 1, rating: 2, missed: 1, late: 2, lost: 2, expected: 4))

        record.mode = .noBook
        XCTAssertEqual(record.signals.missed, 0, "Without a book there's no plan to miss sounds")
    }

    // MARK: - Asking

    func testAsksOnceAfterAReadingOfABookOnTheShelf() {
        let improver = improver()
        let shelved = book()
        XCTAssertTrue(improver.shouldAsk(after: reading(of: shelved, at: 0)))
        XCTAssertFalse(improver.shouldAsk(after: reading(of: nil, at: 0, mode: .noBook)), "Not after reading without a book")
        XCTAssertFalse(improver.shouldAsk(after: nil))

        improver.answer(enable: false, retention: .sevenDays, share: true)
        XCTAssertFalse(improver.shouldAsk(after: reading(of: shelved, at: 10)), "Answered: not asked again")
        XCTAssertFalse(improver.settings.enabled)

        XCTAssertFalse(BookImprover(client: nil, books: books, records: records, catalog: BundledSoundCatalog.shared, defaults: UserDefaults(suiteName: defaultsName + "-none")!)
            .shouldAsk(after: reading(of: shelved, at: 20)), "No server, nothing to ask")
    }

    func testSettingsAreKeptAndRetentionChangesReachTheServer() async {
        let first = improver()
        XCTAssertEqual(first.settings.retention, .sevenDays, "The shortest retention by default")
        XCTAssertTrue(first.settings.share)
        first.answer(enable: true, retention: .thirtyDays, share: false)

        let again = improver()
        XCTAssertEqual(again.settings, ImprovementSettings(asked: true, enabled: true, enabledAt: clock, retention: .thirtyDays, share: false))
        await Task.yield()
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(client.retentions, [.thirtyDays])
    }

    // MARK: - Sending

    func testNothingIsSentBeforeImprovementIsOn() async {
        let shelved = book()
        _ = reading(of: shelved, at: 10, rating: 1)
        let outcomes = await improver().processPending()
        XCTAssertTrue(outcomes.isEmpty)
        XCTAssertTrue(client.checked.isEmpty)
    }

    /// Changed or deleted offline: the server hears of it once it can.
    func testRetentionAndDeletedBooksReachTheServerOnceOnline() async throws {
        let improver = improver()
        improver.answer(enable: true, retention: .sevenDays, share: true)
        client.offline = true
        improver.setRetention(.thirtyDays)
        let gone = UUID()
        improver.bookDeleted(gone, wasSent: true)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(client.retentions.isEmpty)
        XCTAssertTrue(client.deleted.isEmpty)

        client.offline = false
        _ = await improver.processPending()
        XCTAssertEqual(client.retentions, [.thirtyDays])
        XCTAssertEqual(client.deleted, [gone])
        // Sent once only.
        _ = await improver.processPending()
        XCTAssertEqual(client.retentions.count, 1)
        XCTAssertEqual(client.deleted.count, 1)
    }

    /// "Make this book better next time", answered on the summary page:
    /// the reading that prompted it is included.
    func testTurningItOnAfterAReadingIncludesThatReading() async {
        let shelved = book()
        let improver = improver()
        let earlier = reading(of: shelved, at: -500, rating: 1)
        let tonight = reading(of: shelved, at: -100, rating: 1)
        improver.answer(enable: true, retention: .sevenDays, share: true, including: tonight)
        client.decision = ImprovementDecision(improve: true, reason: "rating", capped: false)
        _ = await improver.processPending()
        XCTAssertEqual(client.uploaded.first?.readings, [tonight.id])
        XCTAssertNil(records.all().first { $0.id == earlier.id }?.sentForImprovement, "Readings before it still stay")
    }

    func testReadingsStayOnThePhoneUntilTheServerSaysSoThenGoTogether() async {
        let shelved = book()
        let improver = improver()
        _ = reading(of: shelved, at: -100) // before consent: never sent
        improver.answer(enable: true, retention: .sevenDays, share: true)
        let first = reading(of: shelved, at: 10)

        // The rule doesn't hold yet: only counts went, the reading stays.
        var outcomes = await improver.processPending()
        XCTAssertEqual(outcomes[shelved.id], .kept)
        XCTAssertEqual(client.checked, [[first.id]])
        XCTAssertTrue(client.uploaded.isEmpty)
        XCTAssertNil(records.all().first { $0.id == first.id }?.sentForImprovement)

        // The next reading: the problems of both add up, and both go.
        let second = reading(of: shelved, at: 20, rating: 2)
        client.decision = ImprovementDecision(improve: true, reason: "rating", capped: false)
        outcomes = await improver.processPending()
        XCTAssertEqual(outcomes[shelved.id], .queued)
        XCTAssertEqual(client.checked.last, [first.id, second.id])
        XCTAssertEqual(client.uploaded.first?.readings, [first.id, second.id])
        XCTAssertEqual(client.uploaded.first?.retention, .sevenDays)
        XCTAssertEqual(client.uploaded.first?.share, true)
        XCTAssertTrue(records.all().filter { $0.startedAt >= clock }.allSatisfy { $0.sentForImprovement != nil })
        XCTAssertEqual(books.book(shelved.id)?.awaitingImprovement, true)

        // Sent once only.
        outcomes = await improver.processPending()
        XCTAssertTrue(outcomes.isEmpty)
    }

    func testAReadingTheServerTurnsDownStaysForNextTime() async {
        let shelved = book()
        let improver = improver()
        improver.answer(enable: true, retention: .thirtyDays, share: false)
        let record = reading(of: shelved, at: 10)
        client.decision = ImprovementDecision(improve: true, reason: "problems", capped: false)
        client.outcome = .kept
        _ = await improver.processPending()
        XCTAssertEqual(client.uploaded.count, 1)
        XCTAssertNil(records.all().first { $0.id == record.id }?.sentForImprovement)
        XCTAssertNil(books.book(shelved.id)?.awaitingImprovement)

        client.failing = true
        _ = await improver.processPending()
        XCTAssertNil(records.all().first { $0.id == record.id }?.sentForImprovement, "Offline: tried again later")
    }

    func testFreeImprovementsUsedUpKeepTheReadingsAndOfferPlusOnceADay() async {
        let shelved = book()
        let improver = improver()
        improver.answer(enable: true, retention: .sevenDays, share: false)
        let record = reading(of: shelved, at: 10)
        client.decision = ImprovementDecision(improve: false, reason: nil, capped: false, freeLimit: true)
        let outcomes = await improver.processPending()
        XCTAssertEqual(outcomes[shelved.id], .freeLimit)
        XCTAssertEqual(client.checkedShare, [false], "The server is told whether it's shared")
        XCTAssertTrue(client.uploaded.isEmpty)
        XCTAssertNil(records.all().first { $0.id == record.id }?.sentForImprovement, "Kept for next month")

        XCTAssertTrue(improver.shouldOfferSubscription(after: outcomes))
        XCTAssertFalse(improver.shouldOfferSubscription(after: outcomes), "Not after every reading")
        clock = clock.addingTimeInterval(86_400)
        XCTAssertTrue(improver.shouldOfferSubscription(after: outcomes), "Again the next day")
        XCTAssertFalse(improver.shouldOfferSubscription(after: [shelved.id: .kept]))
    }

    func testSettingsSavedWithKeepForeverStillLoad() throws {
        // A build before "keep" was removed saved this.
        let saved = #"{"asked":true,"enabled":true,"retention":"forever","share":false}"#
        defaults.set(Data(saved.utf8), forKey: ImprovementSettings.defaultsKey)
        let settings = ImprovementSettings.load(from: defaults)
        XCTAssertTrue(settings.enabled, "Still on: the rest of the choices aren't lost")
        XCTAssertFalse(settings.share)
        XCTAssertEqual(settings.retention, .thirtyDays)
        XCTAssertEqual(ImprovementSettings.Retention.allCases, [.sevenDays, .thirtyDays])
    }

    // MARK: - The improved plan

    private func hashedCue(_ id: String, _ phrase: String, in text: String) -> [String: Any] {
        let words = PlanHash.tokens(text, .english)
        let phraseWords = PlanHash.tokens(phrase, .english)
        let start = (0...(words.count - phraseWords.count)).first { Array(words[$0..<$0 + phraseWords.count]) == phraseWords }!
        return ["id": id, "hash": PlanHash.fnv1a(phraseWords.joined(separator: " ")), "len": phraseWords.count,
                "pos": Double(start) / Double(words.count - 1)]
    }

    private func plan(version: Int, pages: [[String: Any]]) throws -> ImprovedPlan {
        let json: [String: Any] = ["version": version, "changes": ["pages": 2, "added": 2, "removed": 1], "pages": pages]
        return try JSONDecoder().decode(ImprovedPlan.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func page(_ position: Int, text: String, cues: [[String: Any]], ambience: [String]? = nil) -> [String: Any] {
        var page: [String: Any] = [
            "position": position, "fingerprint": Array(PlanHash.fingerprint(text, .english)).sorted(), "hasText": true,
            "cues": cues, "elements": [], "upcoming": [], "matches": 0,
        ]
        if let ambience { page["ambience"] = ambience }
        return page
    }

    func testAnImprovedPlanReplacesTheCuesWithPhrasesFoundInTheBooksOwnText() throws {
        let shelved = book()
        let improved = try plan(version: 2, pages: [
            page(1, text: page1, cues: [hashedCue("dog_bark", "the dog barked", in: page1), hashedCue("frog_croak", "a little frog", in: page1)], ambience: ["farm_ambience"]),
            page(2, text: page2, cues: [hashedCue("rain_light", "the rain came down", in: page2)]),
        ])
        let result = improved.apply(to: shelved, catalog: BundledSoundCatalog.shared)
        XCTAssertEqual(result.pages[0].cues.map(\.soundID), ["dog_bark", "frog_croak"])
        XCTAssertEqual(result.pages[0].cues.map(\.trigger), ["the dog barked", "a little frog"])
        XCTAssertEqual(result.pages[0].ambience, ["farm_ambience"])
        XCTAssertEqual(result.pages[1].cues.map(\.soundID), ["rain_light"])
        XCTAssertEqual(result.pages[1].text, page2, "The phone's text stays")
        XCTAssertEqual(result.planVersion, 2)
        XCTAssertEqual(result.awaitingImprovement, false)
        XCTAssertEqual(result.improvementChanges, PlanChanges(pages: 2, added: 2, removed: 1))
    }

    func testABookKnownOnlyByItsCoverGetsPages() throws {
        let cover = StoredBook(id: UUID(), title: "Pip", language: .english, createdAt: clock, pages: [],
                               coverGuess: CoverGuess(sounds: ["dog_bark"], ambience: []))
        XCTAssertTrue(cover.isCoverOnly)
        let heard = "the dog barked at a little frog"
        let improved = try plan(version: 2, pages: [page(1, text: heard, cues: [hashedCue("dog_bark", "the dog barked", in: heard)])])
        let result = improved.apply(to: cover, catalog: BundledSoundCatalog.shared)
        XCTAssertFalse(result.isCoverOnly)
        XCTAssertEqual(result.pages.count, 1)
        XCTAssertEqual(result.pages[0].cues.first?.triggerHash, PlanHash.fnv1a("the dog barked"))
        XCTAssertEqual(result.pages[0].cues.first?.triggerLength, 3)
        XCTAssertTrue(result.pages[0].hasWords, "Followed by its fingerprint")
    }

    func testTheShelfGetsTheNewVersionWhenTheBookIsWaitingForIt() async throws {
        var shelved = book()
        let improver = improver()
        client.plans[shelved.id] = try plan(version: 2, pages: [page(1, text: page1, cues: [hashedCue("frog_croak", "a little frog", in: page1)])])

        let notWaiting = await improver.refresh(shelved.id)
        XCTAssertFalse(notWaiting, "Only books sent for improvement are asked about")

        shelved.awaitingImprovement = true
        books.save(shelved)
        let changed = await improver.refreshAll()
        XCTAssertTrue(changed)
        XCTAssertEqual(books.book(shelved.id)?.planVersion, 2)
        XCTAssertEqual(books.book(shelved.id)?.pages[0].cues.map(\.soundID), ["frog_croak"])
        XCTAssertEqual(books.book(shelved.id)?.pages[1].cues.map(\.soundID), ["thunder"], "A page the plan doesn't change keeps its cues")
        let again = await improver.refreshAll()
        XCTAssertFalse(again)
    }

    func testRemovingASentBookTellsTheServer() async {
        let improver = improver()
        let id = UUID()
        improver.bookDeleted(UUID(), wasSent: false)
        improver.bookDeleted(id, wasSent: true)
        try? await Task.sleep(nanoseconds: 50_000_000)
        XCTAssertEqual(client.deleted, [id])
    }

    // MARK: - What goes over the wire

    func testTheUploadHasTheBookAndTheReadingsWithTheirCounts() throws {
        var shelved = book()
        shelved.pages.append({ () -> BookPage in
            var shared = BookPage(number: 3, status: .ready)
            shared.fingerprint = [1, 2, 3]
            shared.cues = [BookPage.Cue(soundID: "bell", trigger: "", isAmbience: false, type: .action, triggerHash: 42, triggerLength: 2)]
            return shared
        }())
        let book = ImprovementPayload.book(shelved)
        XCTAssertEqual(book["id"] as? String, shelved.id.uuidString)
        XCTAssertEqual(book["isbn"] as? String, "9780000000002")
        XCTAssertEqual(book["planVersion"] as? Int, 1)
        let pages = try XCTUnwrap(book["pages"] as? [[String: Any]])
        XCTAssertEqual(pages[0]["text"] as? String, page1)
        XCTAssertEqual((pages[0]["cues"] as? [[String: String]])?.first, ["id": "dog_bark", "trigger": "the dog barked"])
        XCTAssertEqual(pages[2]["fingerprint"] as? [UInt32], [1, 2, 3])
        XCTAssertEqual((pages[2]["hashedCues"] as? [[String: Any]])?.first?["hash"] as? UInt32, 42)

        let record = reading(of: shelved, at: 0, rating: 3)
        let json = ImprovementPayload.reading(record)
        XCTAssertEqual(json["id"] as? String, record.id.uuidString)
        XCTAssertEqual((json["played"] as? [[String: Any]])?[1]["source"] as? String, "live")
        XCTAssertEqual((json["played"] as? [[String: Any]])?[1]["late"] as? Bool, true)
        XCTAssertEqual((json["heard"] as? [[String: Any]])?.first?["text"] as? String, "the dog barked at a little frog")
        XCTAssertEqual(json["signals"] as? [String: Int], ["wrong": 0, "rating": 3, "missed": 1, "late": 1, "lost": 0, "expected": 2])
        XCTAssertNil(json["offBook"])
        XCTAssertNotNil(try? JSONSerialization.data(withJSONObject: ["readings": [json], "book": book]))
    }

    func testTheBackendClientTalksToTheImproveEndpoints() async throws {
        StubServer.reset()
        defer { StubServer.reset() }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        let session = URLSession(configuration: config)
        let backend = Backend(baseURL: URL(string: "https://api.test")!, apiSession: session, downloadSession: session, sessions: StaticSessions())
        let client = BackendImprovementClient(backend: backend)
        let shelved = book()
        let record = reading(of: shelved, at: 0, rating: 2)

        StubServer.routes["/v1/improve/check"] = { request in
            XCTAssertEqual((request.body["book"] as? [String: Any])?["id"] as? String, shelved.id.uuidString)
            XCTAssertEqual(((request.body["readings"] as? [[String: Any]])?.first?["signals"] as? [String: Any])?["rating"] as? Int, 2)
            XCTAssertNil((request.body["readings"] as? [[String: Any]])?.first?["heard"], "The check is counts only")
            XCTAssertEqual(request.body["share"] as? Bool, true)
            return (200, ["improve": true, "reason": "rating", "capped": false, "version": 1])
        }
        StubServer.routes["/v1/improve/upload"] = { request in
            XCTAssertEqual(request.body["retention"] as? String, "30d")
            XCTAssertEqual(request.body["share"] as? Bool, false)
            return (200, ["status": "queued", "reason": "rating", "job": 1])
        }
        let decision = try await client.check(shelved, readings: [record], share: true)
        XCTAssertEqual(decision, ImprovementDecision(improve: true, reason: "rating", capped: false))
        let outcome = try await client.upload(shelved, readings: [record], retention: .thirtyDays, share: false)
        XCTAssertEqual(outcome, .queued)
        let none = try await client.plan(of: shelved.id)
        XCTAssertNil(none, "404: not improved yet")
        XCTAssertEqual(StubServer.requests.map(\.authorization), Array(repeating: "Bearer TEST", count: 3))

        // The free plan's improvements that aren't shared are used up.
        let used = ["perBook": 2, "perMonth": 5, "bookUsed": 2, "monthUsed": 2]
        StubServer.routes["/v1/improve/check"] = { _ in (200, ["improve": false, "reason": NSNull(), "capped": false, "freeLimit": used, "version": 1]) }
        StubServer.routes["/v1/improve/upload"] = { _ in (200, ["status": "kept", "capped": false, "freeLimit": used]) }
        let limited = try await client.check(shelved, readings: [record], share: false)
        XCTAssertTrue(limited.freeLimit)
        let kept = try await client.upload(shelved, readings: [record], retention: .thirtyDays, share: false)
        XCTAssertEqual(kept, .freeLimit)
    }
}
