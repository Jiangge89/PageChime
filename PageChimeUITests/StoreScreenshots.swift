import StoreKitTest
import XCTest

/// Takes the App Store screenshots: a shelf of our own made-up books, one of
/// them read aloud. Skipped unless STORE_SHOTS names the folder with the
/// book pictures (scripts/store-screenshots/art.py); needs the backend, started
/// with `--var FREE_LIMITS:false` because the shelf has four new books. The
/// folder is the art of one language (art/en); STORE_LANGUAGE names another
/// one the app should be in, for the website's screenshots:
///
///   TEST_RUNNER_STORE_SHOTS=<folder> TEST_RUNNER_STORE_LANGUAGE=ja TEST_RUNNER_PAGECHIME_LIVE_BACKEND=http://localhost:8787 \
///   xcodebuild test -only-testing:PageChimeUITests/StoreScreenshots ...
final class StoreScreenshots: XCTestCase {
    /// Cover first; the last one added comes first on the shelf.
    private static let books = [
        ["farm-cover", "farm-1"], ["owl-cover", "owl-1"], ["harbor-cover", "harbor-1"], ["fox-cover", "fox-1", "fox-2", "fox-3"],
    ]
    /// Written by art.py next to the pictures.
    private struct Script: Decodable {
        let story: String
        let labels: [String: String]
    }

    private var script = Script(story: "", labels: [:])
    private var language: String { ProcessInfo.processInfo.environment["STORE_LANGUAGE"] ?? "en" }
    private func label(_ key: String) -> String { script.labels[key] ?? key }

    private var folder = ""

    override func setUpWithError() throws {
        continueAfterFailure = false
        guard let shots = ProcessInfo.processInfo.environment["STORE_SHOTS"] else {
            throw XCTSkip("Set STORE_SHOTS to the folder of book pictures")
        }
        folder = shots
        script = try JSONDecoder().decode(Script.self, from: Data(contentsOf: URL(fileURLWithPath: "\(shots)/story.json")))
    }

    private func launch(reset: Bool = false, photos: [String] = [], environment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-hasCompletedOnboarding", "YES", "-dimWhileReading", "NO", "-AppleLanguages", "(\(language))"]
        if reset { app.launchArguments.append("-ui-reset-state") }
        app.launchEnvironment = environment
        app.launchEnvironment["UITEST_BACKEND_URL"] = ProcessInfo.processInfo.environment["PAGECHIME_LIVE_BACKEND"]
        if !photos.isEmpty {
            app.launchEnvironment["UITEST_PHOTOS"] = photos.map { "\(folder)/\($0).png" }.joined(separator: "||")
        }
        app.launch()
        return app
    }

    private func keep(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    func testShelfPagesReadingAndRecap() {
        for (index, book) in Self.books.enumerated() {
            let app = launch(reset: index == 0, photos: book)
            app.buttons["scanBook"].tap()
            let ready = NSPredicate(format: "label CONTAINS %@", label("%lld pages ready").replacingOccurrences(of: "%lld", with: "\(book.count)"))
            let progress = app.descendants(matching: .any)["bookProgress"]
            wait(for: [expectation(for: ready, evaluatedWith: progress)], timeout: 120)
            sleep(3) // The book's overview is saved with it.
            app.buttons[label("Back")].tap()
            XCTAssertTrue(app.buttons["shelfBook"].firstMatch.waitForExistence(timeout: 5))
        }

        let app = launch(environment: ["UITEST_SPEECH": script.story])
        XCTAssertTrue(app.buttons["shelfBook"].firstMatch.waitForExistence(timeout: 10))
        sleep(1)
        keep("home")
        app.buttons["shelfBook"].firstMatch.tap()
        XCTAssertTrue(app.buttons[label("Start reading")].waitForExistence(timeout: 10))
        sleep(1)
        keep("pages")
        app.buttons[label("Start reading")].tap()
        XCTAssertTrue(app.descendants(matching: .any)["readingCenter"].waitForExistence(timeout: 10))
        for moment in 1...14 {
            sleep(1)
            keep("reading-\(moment)")
        }
        app.buttons[label("Stop reading")].tap()
        XCTAssertTrue(app.staticTexts[label("The end.")].waitForExistence(timeout: 5))
        app.buttons["rate5"].tap()
        sleep(1)
        keep("recap")
    }

    func testFamily() {
        let app = launch(environment: ["UITEST_ACCOUNT": "signed-in-family"])
        app.buttons[label("Settings")].tap()
        let row = app.buttons["openFamily"]
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.descendants(matching: .any)["familyMember-2"].waitForExistence(timeout: 5))
        sleep(1)
        keep("family")
    }

    /// Also the review screenshot of both subscriptions.
    func testPaywall() throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PageChime", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.clearTransactions()
        let app = launch(environment: ["UITEST_ACCOUNT": "signed-in-free"])
        app.buttons[label("Settings")].tap()
        let row = app.buttons["upgrade"]
        for _ in 0..<5 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "39.99")).firstMatch.waitForExistence(timeout: 15))
        sleep(1)
        keep("paywall")
    }
}
