import XCTest
@testable import PageChime

final class BookStoreTests: XCTestCase {
    private var directory: URL!
    private var store: BookStore!

    override func setUp() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("BookStore-\(UUID().uuidString)")
        store = BookStore(directory: directory)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private func book(_ title: String, created: TimeInterval, read: TimeInterval? = nil) -> StoredBook {
        var page = BookPage(number: 1, text: "The wolf howled.", status: .ready)
        page.cues = [BookPage.Cue(soundID: "wolf_howl", trigger: "wolf howled", isAmbience: false, type: .animal)]
        page.elements = ["owl_hoot"]
        page.ambience = ["night_ambience"]
        page.ambienceSeconds = 45
        var failed = BookPage(number: 2, text: "Page two.")
        failed.status = .failed("Couldn't find this page's sounds")
        return StoredBook(
            id: UUID(), title: title, language: .english, createdAt: Date(timeIntervalSince1970: created),
            lastReadAt: read.map(Date.init(timeIntervalSince1970:)), pages: [page, failed],
            overview: BookOverview(brief: "Characters: wolf (wolf_howl).", sounds: ["wolf_howl"])
        )
    }

    func testBooksAreKeptAndListedMostRecentlyReadFirst() {
        let old = book("Old", created: 100, read: 500)
        let new = book("New", created: 300)
        store.save(old)
        store.save(new)
        XCTAssertEqual(store.all().map(\.title), ["Old", "New"])
        XCTAssertEqual(store.book(old.id), old, "Pages, cues, statuses and overview come back as saved")

        store.saveCover(BookStore.coverThumbnail(from: UIGraphicsImageRenderer(size: CGSize(width: 900, height: 1200)).image { _ in })!, for: new.id)
        let cover = try? XCTUnwrap(store.cover(for: new.id))
        XCTAssertEqual(max(cover?.size.width ?? 0, cover?.size.height ?? 0), 240)

        store.delete(new.id)
        XCTAssertEqual(store.all().map(\.title), ["Old"])
        XCTAssertNil(store.cover(for: new.id))
    }

    func testTitleComesFromTheFirstLineOfWords() {
        let pages = [BookPage(number: 1, text: ""), BookPage(number: 2, text: "Where the Wild Sounds Are\nby Someone")]
        XCTAssertEqual(StoredBook.title(from: pages, language: .english, date: Date()), "Where the Wild Sounds Are")
        XCTAssertTrue(StoredBook.title(from: [BookPage(number: 1)], language: .chinese, date: Date()).hasPrefix("拍于"))
    }
}
