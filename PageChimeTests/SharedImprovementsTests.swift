import XCTest
@testable import PageChime

/// Other families' improvements reaching a book already on the shelf
/// (SharedImprovements.swift, backend/src/sharing.ts).
@MainActor
final class SharedImprovementsTests: XCTestCase {
    // Original text, written for these tests.
    private let page1 = "Pip the puppy ran into the garden. The dog barked at a little frog by the pond."
    private let page2 = "Then the rain came down and thunder rolled over the hill. Pip ran home."
    private let isbn = "9780000000002"
    private let clock = Date(timeIntervalSince1970: 1_800_000_000)

    private var directory: URL!
    private var books: BookStore!
    private var defaults: UserDefaults!
    private var defaultsName: String!
    private var client: FakeImprovementClient!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("SharedImprovements-\(UUID().uuidString)")
        books = BookStore(directory: directory.appendingPathComponent("Books"))
        defaultsName = "SharedImprovementsTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsName)
        client = FakeImprovementClient()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        defaults.removePersistentDomain(forName: defaultsName)
    }

    private func improver() -> BookImprover {
        BookImprover(client: client, books: books, records: ReadingRecordStore(directory: directory.appendingPathComponent("Readings")),
                     catalog: BundledSoundCatalog.shared, defaults: defaults, now: { [clock] in clock })
    }

    /// Photographed pages 1 and 2, and page 3 known only from a shared plan.
    private func book(isbn: String? = "9780000000002") -> StoredBook {
        var first = BookPage(number: 1, text: page1, status: .ready)
        first.cues = [BookPage.Cue(soundID: "dog_bark", trigger: "the dog barked", isAmbience: false, type: .animal)]
        var second = BookPage(number: 2, text: page2, status: .ready)
        second.cues = [BookPage.Cue(soundID: "thunder", trigger: "thunder rolled", isAmbience: false, type: .weather)]
        var third = BookPage(number: 3, status: .ready)
        third.fingerprint = [11, 22, 33]
        third.cues = [BookPage.Cue(soundID: "bell", trigger: "", isAmbience: false, type: .action, triggerHash: 42, triggerLength: 2)]
        let book = StoredBook(id: UUID(), title: "Pip", language: .english, createdAt: clock, pages: [first, second, third], isbn: isbn)
        books.save(book)
        return book
    }

    private func cue(_ id: String, _ phrase: String, in text: String) -> [String: Any] {
        let words = PlanHash.tokens(text, .english)
        let phraseWords = PlanHash.tokens(phrase, .english)
        let start = (0...(words.count - phraseWords.count)).first { Array(words[$0..<$0 + phraseWords.count]) == phraseWords }!
        return ["id": id, "hash": PlanHash.fnv1a(phraseWords.joined(separator: " ")), "len": phraseWords.count,
                "pos": Double(start) / Double(words.count - 1)]
    }

    private func sharedPage(_ position: Int, text: String, cues: [[String: Any]]) -> [String: Any] {
        ["position": position, "fingerprint": Array(PlanHash.fingerprint(text, .english)).sorted(), "hasText": true,
         "cues": cues, "elements": [], "upcoming": [], "matches": 1]
    }

    /// As GET /v1/books/<isbn>?since=1 answers after two families' improvements.
    private func plan(version: Int = 3) throws -> SharedBookPlan {
        let thunder = cue("thunder", "thunder rolled", in: page2)
        let json: [String: Any] = [
            "isbn": isbn, "language": "en", "overview": NSNull(),
            "pages": [
                sharedPage(1, text: page1, cues: [cue("dog_bark", "the dog barked", in: page1), cue("frog_croak", "a little frog", in: page1)]),
                sharedPage(2, text: page2, cues: [cue("storm", "thunder rolled", in: page2)]),
                ["position": 3, "fingerprint": [11, 22, 33], "hasText": true, "cues": [], "elements": [], "upcoming": [], "matches": 1],
            ],
            "version": version, "families": 2, "mine": ["accepted": 1, "pending": 1],
            "changes": [
                ["version": 2, "page": 1, "edit": ["kind": "removeCue", "id": "thunder", "pos": thunder["pos"]!]],
                ["version": 2, "page": 1, "edit": ["kind": "addCue", "cue": cue("storm", "thunder rolled", in: page2)]],
                ["version": 3, "page": 0, "edit": ["kind": "addCue", "cue": cue("frog_croak", "a little frog", in: page1)]],
                ["version": 3, "page": 0, "edit": ["kind": "addElement", "id": "duck_quack"]],
                ["version": 3, "page": 2, "edit": ["kind": "addCue", "cue": ["id": "duck_quack", "hash": 77, "len": 2, "pos": 0.5]]],
                ["version": 3, "page": 0, "edit": ["kind": "somethingNew"]],
            ],
        ]
        return try JSONDecoder().decode(SharedBookPlan.self, from: JSONSerialization.data(withJSONObject: json))
    }

    func testOtherFamiliesEditsGoIntoTheBooksOwnPages() throws {
        let shelved = book()
        let result = try plan().applyChanges(to: shelved, catalog: BundledSoundCatalog.shared)
        XCTAssertEqual(result.pages[0].cues.map(\.soundID), ["dog_bark", "frog_croak"])
        XCTAssertEqual(result.pages[0].cues.map(\.trigger), ["the dog barked", "a little frog"], "Phrases found in this phone's own text")
        XCTAssertEqual(result.pages[0].elements, ["duck_quack"])
        XCTAssertEqual(result.pages[1].cues.map(\.soundID), ["storm"])
        XCTAssertEqual(result.pages[1].cues.first?.trigger, "thunder rolled")
        XCTAssertEqual(result.pages[2].cues.map(\.soundID), ["bell", "duck_quack"], "A page known by its fingerprint gets the hashed cue")
        XCTAssertEqual(result.pages[2].cues.last?.triggerHash, 77)
        XCTAssertEqual(result.pages[1].text, page2, "The text stays the phone's")
        XCTAssertEqual(result.sharedImprovements, SharedImprovements(version: 3, families: 2, accepted: 1, pending: 1, applied: 5))
    }

    func testEditsAlreadyInTheBookChangeNothing() throws {
        let once = try plan().applyChanges(to: book(), catalog: BundledSoundCatalog.shared)
        var again = once
        again.sharedImprovements?.version = 0
        let twice = try plan().applyChanges(to: again, catalog: BundledSoundCatalog.shared)
        XCTAssertEqual(twice.pages, once.pages)
        XCTAssertEqual(twice.sharedImprovements?.applied, 5)
    }

    func testOnlyEditsSinceTheBooksVersionAndNeverASoundTheFamilyMarkedWrong() throws {
        var shelved = book()
        shelved.sharedImprovements = SharedImprovements(version: 2, families: 1, accepted: 0, pending: 0, applied: 0)
        shelved.feedback = [SoundFeedback(page: 1, soundID: "frog_croak", replacement: nil, trigger: "a little frog", at: clock)]
        let result = try plan().applyChanges(to: shelved, catalog: BundledSoundCatalog.shared)
        XCTAssertEqual(result.pages[1].cues.map(\.soundID), ["thunder"], "Version 2's edits were in it already")
        XCTAssertEqual(result.pages[0].cues.map(\.soundID), ["dog_bark"], "Marked wrong here: not put back")
        XCTAssertEqual(result.sharedImprovements?.applied, 2)
    }

    func testAPageThisPhoneKnowsByItsFingerprintMatches() throws {
        let matches = try plan().matchIndices(book().pages, language: .english)
        XCTAssertEqual(matches, [1: 0, 2: 1, 3: 2])
    }

    // MARK: - When the book opens

    func testOpeningTheBookCatchesUpOnceAndKeepsTheCredits() async throws {
        let shelved = book()
        client.shared[isbn] = try plan()
        let improver = improver()
        let changed = await improver.refresh(shelved.id)
        XCTAssertTrue(changed)
        XCTAssertEqual(client.sharedAsked.map(\.since), [0])
        XCTAssertEqual(books.book(shelved.id)?.sharedImprovements?.version, 3)
        XCTAssertEqual(books.book(shelved.id)?.pages[1].cues.map(\.soundID), ["storm"])

        let again = await improver.refresh(shelved.id)
        XCTAssertFalse(again, "Nothing new")
        XCTAssertEqual(client.sharedAsked.map(\.since), [0, 3])
    }

    func testABookWithoutABarcodeIsntAskedAbout() async {
        let shelved = book(isbn: nil)
        let changed = await improver().refresh(shelved.id)
        XCTAssertFalse(changed)
        XCTAssertTrue(client.sharedAsked.isEmpty)
    }

    func testTheSharingSwitchReachesTheServer() async {
        let improver = improver()
        improver.setShare(true)
        improver.setShare(false)
        improver.setShare(false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(client.sharing, [false], "Only a change is sent")
    }

    func testTheSharingSwitchIsSentAgainAfterBeingOffline() async {
        let improver = improver()
        client.failing = true
        improver.setShare(false)
        try? await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertTrue(client.sharing.isEmpty)
        client.failing = false
        _ = await improver.processPending()
        XCTAssertEqual(client.sharing, [false])
        _ = await improver.processPending()
        XCTAssertEqual(client.sharing, [false], "Sent once")
    }

    func testTheBackendClientAsksForTheSharedPlanAndTheSwitch() async throws {
        StubServer.reset()
        defer { StubServer.reset() }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        let session = URLSession(configuration: config)
        let backend = Backend(baseURL: URL(string: "https://api.test")!, apiSession: session, downloadSession: session, sessions: StaticSessions())
        let client = BackendImprovementClient(backend: backend)
        StubServer.routes["/v1/books/\(isbn)"] = { _ in
            (200, ["isbn": self.isbn, "overview": NSNull(), "pages": [], "version": 2, "families": 1, "mine": ["accepted": 0, "pending": 2], "changes": []])
        }
        StubServer.routes["/v1/improve/share"] = { request in
            XCTAssertEqual(request.body["share"] as? Bool, false)
            return (200, ["jobs": 0, "withdrawn": 2])
        }
        let plan = try await client.sharedPlan(isbn: isbn, language: .english, since: 1)
        XCTAssertEqual(plan?.version, 2)
        XCTAssertEqual(plan?.mine, SharedBookPlan.Mine(accepted: 0, pending: 2))
        try await client.setSharing(false)
        XCTAssertEqual(StubServer.requests.map(\.path), ["/v1/books/\(isbn)", "/v1/improve/share"])
        let invalid = try await client.sharedPlan(isbn: "123", language: .english, since: 0)
        XCTAssertNil(invalid)
    }
}
