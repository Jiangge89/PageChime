import XCTest
@testable import PageChime

final class SharedPlanTests: XCTestCase {
    func testHashesMatchTheServer() {
        // The same vectors are checked in backend/test/shared.test.mjs.
        XCTAssertEqual(PlanHash.fnv1a(""), 0x811C_9DC5)
        XCTAssertEqual(PlanHash.fnv1a("the wolf"), 0x8D8F_5084)
        XCTAssertEqual(PlanHash.fnv1a("小 狗 叫"), 0x4CD7_CCEB)
        XCTAssertEqual(PlanHash.tokens("Don’t STOP, Mr. Fox!", .english), ["dont", "stop", "mr", "fox"])
        XCTAssertEqual(PlanHash.tokens("小狗，汪汪叫。", .chinese), ["小", "狗", "汪", "汪", "叫"])
    }

    private let pageText = "The wolf howled at the moon.\nThen he knocked on the door, knock knock!"

    private func sharedPage(position: Int, text: String, cues: [SharedBookPlan.Cue], arrival: String? = nil) -> SharedBookPlan.Page {
        SharedBookPlan.Page(
            position: position, fingerprint: Array(PlanHash.fingerprint(text, .english)), hasText: !text.isEmpty,
            cues: cues, ambience: ["night_ambience"], elements: ["owl_hoot"], arrival: arrival, upcoming: [], matches: 1
        )
    }

    func testCuesAreFoundAgainFromTheirHashes() {
        let page = sharedPage(position: 1, text: pageText, cues: [
            .init(id: "wolf_howl", hash: PlanHash.fnv1a("the wolf howled"), len: 3, pos: 0),
            .init(id: "door_knock", hash: PlanHash.fnv1a("knock knock"), len: 2, pos: 0.92),
            .init(id: "dog_bark", hash: PlanHash.fnv1a("the dog barked"), len: 3, pos: 0.5),
        ])
        // This family's photo read slightly differently.
        let cues = SharedBookPlan.cues(of: page, in: "The wolf howled at the m00n. Then he knocked on the door knock knock", language: .english)
        XCTAssertEqual(cues.map(\.id), ["wolf_howl", "door_knock"], "A phrase this photo doesn't have is left out")
        XCTAssertEqual(cues.map(\.trigger), ["the wolf howled", "knock knock"])

        let chinese = SharedBookPlan.Page(
            position: 1, fingerprint: [], hasText: true,
            cues: [.init(id: "dog_bark", hash: PlanHash.fnv1a("小 狗 汪 汪 叫"), len: 5, pos: 0.3)],
            ambience: nil, elements: [], arrival: nil, upcoming: [], matches: 1
        )
        XCTAssertEqual(SharedBookPlan.cues(of: chinese, in: "早上，小狗汪汪叫。", language: .chinese).map(\.trigger), ["小狗汪汪叫"])
    }

    func testPagesMatchByFingerprintAndPicturePagesByPlace() {
        let second = "In the morning the birds began to sing in the tall trees."
        let plan = SharedBookPlan(isbn: "9780306406157", overview: nil, pages: [
            sharedPage(position: 1, text: pageText, cues: []),
            sharedPage(position: 2, text: "", cues: [], arrival: "wolf_howl"),
            sharedPage(position: 3, text: second, cues: []),
        ])
        let local = [
            BookPage(number: 1, text: "A page the first family didn't photograph, about a duck in a pond."),
            BookPage(number: 2, text: pageText),
            BookPage(number: 3),
            BookPage(number: 4, text: second),
        ]
        let matches = plan.match(local, language: .english)
        XCTAssertNil(matches[1])
        XCTAssertEqual(matches[2]?.position, 1)
        XCTAssertEqual(matches[3]?.position, 2, "The picture page after a matched page")
        XCTAssertEqual(matches[4]?.position, 3)
    }

    func testISBNs() {
        XCTAssertTrue(ISBN.isValid("9780306406157"))
        XCTAssertFalse(ISBN.isValid("9780306406158"))
        XCTAssertFalse(ISBN.isValid("4006381333931"), "Not a book")
    }

    /// The simulator can't run Vision's barcode reader (no Neural Engine),
    /// so this runs only on a device. The rendered barcode was checked with
    /// Vision on a Mac.
    func testVisionReadsTheBarcodeOnABackCover() async throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Vision barcode detection needs a device")
        #else
        let photo = try XCTUnwrap(UITestHooks.renderBarcode("9780306406157"))
        let isbn = await VisionBarcodeReader().isbn(in: photo)
        XCTAssertEqual(isbn, "9780306406157")
        #endif
    }

    func testTheTestBarcodeReaderReadsRenderedBarcodes() async throws {
        let reader = RenderedBarcodeReader()
        let isbn = await reader.isbn(in: try XCTUnwrap(UITestHooks.renderBarcode("9787020002207")))
        XCTAssertEqual(isbn, "9787020002207")
        let page = await reader.isbn(in: UITestHooks.renderPage("Once upon a time there was a little wolf."))
        XCTAssertNil(page)
    }
}
