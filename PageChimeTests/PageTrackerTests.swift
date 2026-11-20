import XCTest
@testable import PageChime

final class PageTrackerTests: XCTestCase {
    private let book = [
        "Once upon a time a little duck lived by a big pond. Every morning the duck went for a swim.",
        "One day the sky grew dark and the rain began to fall. The duck hid under a leaf.",
        "Then a frog hopped by. Come with me, said the frog, I know a dry place.",
        "They went into a cave where water dripped from the stones. The duck went for a swim.",
    ]

    /// Feeds `text` a word at a time onto `transcript`, like speech recognition.
    private func read(_ text: String, into transcript: inout String, tracker: inout PageTracker) -> [PageTracker.Event] {
        var events: [PageTracker.Event] = []
        for word in text.split(separator: " ") {
            transcript += (transcript.isEmpty ? "" : " ") + word
            if let event = tracker.observe(transcript) { events.append(event) }
        }
        return events
    }

    func testFollowsIntoTheNextPageWithinAFewWords() {
        var tracker = PageTracker(pages: book, language: .english)
        var transcript = ""
        XCTAssertEqual(read(book[0], into: &transcript, tracker: &tracker), [])
        XCTAssertTrue(tracker.finishedPage)

        let words = book[1].split(separator: " ")
        var turnedAfter: Int?
        for (index, word) in words.enumerated() {
            transcript += " " + word
            if tracker.observe(transcript) == .turned(to: 2) { turnedAfter = index + 1; break }
        }
        XCTAssertEqual(tracker.current, 2)
        XCTAssertLessThanOrEqual(turnedAfter ?? .max, 7, "Turns within a few words of the new page")
    }

    func testAPhraseFromALaterPageDoesNotMoveIt() {
        var tracker = PageTracker(pages: book, language: .english)
        var transcript = ""
        // "the duck went for a swim" is on page 1 and page 4.
        _ = read(book[0], into: &transcript, tracker: &tracker)
        XCTAssertEqual(tracker.current, 1)
    }

    func testSkippingAheadIsFollowedAfterAFewWords() {
        var tracker = PageTracker(pages: book, language: .english)
        var transcript = ""
        _ = read("Once upon a time a little duck", into: &transcript, tracker: &tracker)
        let events = read("They went into a cave where water dripped from the stones", into: &transcript, tracker: &tracker)
        XCTAssertEqual(events, [.turned(to: 4)])
    }

    func testTalkingAboutThePicturesLosesThePageUntilReadingResumes() {
        var tracker = PageTracker(pages: book, language: .english, current: 2)
        var transcript = ""
        _ = read("One day the sky grew dark", into: &transcript, tracker: &tracker)
        let chat = "look at that can you see him there he is hiding do you think he is cold I think he wants to go home now what do you think"
        XCTAssertEqual(read(chat, into: &transcript, tracker: &tracker), [.lost])
        XCTAssertTrue(tracker.isLost)
        let events = read("Then a frog hopped by. Come with me", into: &transcript, tracker: &tracker)
        XCTAssertEqual(events, [.found(3)])
        XCTAssertFalse(tracker.isLost)
    }

    func testAPictureOnlyPageIsEnteredAfterAPauseAtTheEndOfThePageBefore() {
        var tracker = PageTracker(pages: [book[0], "", book[2]], language: .english)
        var transcript = ""
        _ = read("Once upon a time a little duck lived", into: &transcript, tracker: &tracker)
        XCTAssertNil(tracker.pause(), "Not at the end of the page yet")
        _ = read("by a big pond. Every morning the duck went for a swim.", into: &transcript, tracker: &tracker)
        XCTAssertEqual(tracker.pause(), .turned(to: 2))
        XCTAssertNil(tracker.pause(), "The page after has words")

        // Reading straight on from a picture page goes to the next text page.
        let events = read("Then a frog hopped by. Come with me", into: &transcript, tracker: &tracker)
        XCTAssertEqual(events, [.turned(to: 3)])
    }

    func testNamingSomethingDrawnOnAPicturePageEntersIt() {
        var tracker = PageTracker(pages: [book[0], "", book[2]], language: .english)
        var transcript = ""
        XCTAssertNil(tracker.heardSomethingOnNextPage(), "Not before page 1 is read")
        _ = read(book[0], into: &transcript, tracker: &tracker)
        XCTAssertEqual(tracker.heardSomethingOnNextPage(), .turned(to: 2))
    }

    func testTurningByHandIsFollowedOnFromThere() {
        var tracker = PageTracker(pages: book, language: .english)
        tracker.move(to: 3)
        var transcript = ""
        XCTAssertEqual(read(book[2], into: &transcript, tracker: &tracker), [])
        XCTAssertEqual(tracker.current, 3)
        XCTAssertEqual(read(book[3], into: &transcript, tracker: &tracker), [.turned(to: 4)])
    }

    func testFollowsABookKnownOnlyByItsFingerprints() {
        // Only the cover was photographed; a shared plan gave each page's fingerprint.
        let pages = book.map { text -> BookPage in
            var page = BookPage(number: 1, status: .ready)
            page.fingerprint = Array(PlanHash.fingerprint(text, .english))
            return page
        }
        var tracker = PageTracker(book: pages, language: .english)
        var transcript = ""
        XCTAssertEqual(read(book[0], into: &transcript, tracker: &tracker), [])
        XCTAssertTrue(tracker.finishedPage, "Progress comes from how much of the page was heard")
        XCTAssertEqual(read(book[1], into: &transcript, tracker: &tracker), [.turned(to: 2)])
        XCTAssertEqual(tracker.isFromTheBook("The duck hid under a leaf"), true)
        XCTAssertEqual(tracker.isFromTheBook("look at his funny little hat over there"), false)
    }

    func testChinese() {
        let pages = ["从前有一只小鸭子，它住在大池塘边。每天早上小鸭子都去游泳。", "有一天天黑了，开始下雨了。小鸭子躲在一片叶子下面。"]
        var tracker = PageTracker(pages: pages, language: .chinese)
        var transcript = ""
        for character in pages[0] + pages[1] {
            transcript.append(character)
            _ = tracker.observe(transcript)
        }
        XCTAssertEqual(tracker.current, 2)
    }

    func testMisheardWordsStillFollow() {
        var tracker = PageTracker(pages: book, language: .english)
        var transcript = ""
        _ = read(book[0], into: &transcript, tracker: &tracker)
        // Two words misheard.
        let events = read("One day the sky through dark and the brain began to fall", into: &transcript, tracker: &tracker)
        XCTAssertEqual(events, [.turned(to: 2)])
    }
}
