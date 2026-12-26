import XCTest

/// Drives the app the way a parent would. The microphone is a scripted
/// reader (`UITEST_SPEECH`) and the camera returns rendered pages
/// (`UITEST_PAGES`); everything else is the real app. Tests that scan pages
/// need the backend running and PAGECHIME_LIVE_BACKEND set:
///
///   TEST_RUNNER_PAGECHIME_LIVE_BACKEND=1 xcodebuild test -only-testing:PageChimeUITests ...
final class ReadingFlowUITests: XCTestCase {
    static let demoEnglish = "The dog barked, then thunder rolled and rain began to fall."
    static let demoChinese = "小狗汪汪叫，天上打雷了，接着下起了雨。"
    static let pageOne = """
    Suddenly a big grey wolf stepped out from behind an oak. The wolf howled at the moon. \
    He knocked on the cottage door, knock knock. The old door creaked open. \
    Thunder rolled across the sky and rain poured down on the little house.
    """
    static let pageTwo = "Inside, a fire crackled in the fireplace. A little bird sang by the window, and far away a dog barked."

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(
        onboarding: Bool = false, speech: String? = nil, pages: [String] = [], backendURL: String? = nil, isbn: String? = nil,
        cover: String? = nil, appLanguage: String? = nil
    ) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-ui-reset-state"]
        // The language the phone is in; picking a reading language switches the app.
        if let appLanguage { app.launchArguments += ["-AppleLanguages", "(\(appLanguage))"] }
        if !onboarding { app.launchArguments += ["-hasCompletedOnboarding", "YES"] }
        if let speech { app.launchEnvironment["UITEST_SPEECH"] = speech }
        // PAGECHIME_LIVE_BACKEND=http://localhost:8787 points the app there
        // (in the simulator the Mac's LAN address in project.yml may be stale).
        let live = ProcessInfo.processInfo.environment["PAGECHIME_LIVE_BACKEND"].flatMap { $0.hasPrefix("http") ? $0 : nil }
        if let url = backendURL ?? live { app.launchEnvironment["UITEST_BACKEND_URL"] = url }
        if !pages.isEmpty { app.launchEnvironment["UITEST_PAGES"] = pages.joined(separator: "||") }
        if let isbn { app.launchEnvironment["UITEST_ISBN"] = isbn }
        if let cover { app.launchEnvironment["UITEST_COVER"] = cover }
        app.launch()
        return app
    }

    private func requireLiveBackend() throws {
        guard ProcessInfo.processInfo.environment["PAGECHIME_LIVE_BACKEND"] != nil else {
            throw XCTSkip("Set PAGECHIME_LIVE_BACKEND (and run the backend) for scanning tests")
        }
    }

    // MARK: - Onboarding

    func testFirstLaunchShowsOnboardingOnceAndSkipGoesHome() {
        let app = launch(onboarding: true)
        XCTAssertTrue(app.staticTexts["welcomeTitle"].waitForExistence(timeout: 10))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))

        // Remembered across launches.
        app.terminate()
        let again = XCUIApplication()
        again.launchArguments = ["-ui-testing"]
        again.launch()
        XCTAssertTrue(again.buttons["scanBook"].waitForExistence(timeout: 10))
        XCTAssertFalse(again.staticTexts["welcomeTitle"].exists)
    }

    func testOnboardingDemoHearsTheSentenceAndFinishes() {
        let app = launch(onboarding: true, speech: Self.demoEnglish)
        app.buttons["Get started"].tap()
        app.buttons["Turn on the microphone"].tap()
        XCTAssertTrue(app.staticTexts["That's PageChime."].waitForExistence(timeout: 20), "The demo sentence should set off its sounds")
        app.buttons["Continue"].tap()
        XCTAssertTrue(app.staticTexts["For the best results"].waitForExistence(timeout: 5))
        app.buttons["Start my first story"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))
    }

    func testGuideCanBeReplayedFromSettings() {
        let app = launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["analyzePicturesToggle"].waitForExistence(timeout: 5), "The picture setting is there")
        let guide = app.buttons["How to use PageChime"]
        // Subscription, improvement and account sections sit above it now.
        for _ in 0..<4 where !(guide.waitForExistence(timeout: 1) && guide.isHittable) { app.swipeUp() }
        XCTAssertTrue(guide.waitForExistence(timeout: 5))
        guide.tap()
        XCTAssertTrue(app.staticTexts["welcomeTitle"].waitForExistence(timeout: 5))
        app.buttons["Skip"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))
    }

    // MARK: - Reading

    func testNoConnectionIsExplainedWhileKeywordSoundsStillPlay() {
        // Nothing listens on port 9, like a phone with no internet.
        let app = launch(
            speech: "Once upon a time a little dog lived in a quiet house on the hill, and the dog barked at the moon.",
            backendURL: "http://127.0.0.1:9"
        )
        app.buttons["readWithoutScanning"].tap()

        let notice = app.descendants(matching: .any)["noticeLine"]
        XCTAssertTrue(notice.waitForExistence(timeout: 5))
        let offline = NSPredicate(format: "label CONTAINS 'No internet'")
        expectation(for: offline, evaluatedWith: notice)
        waitForExpectations(timeout: 20)

        // The keyword sound shipped with the app still plays.
        waitFor(app.descendants(matching: .any)["readingCenter"], label: "Dog bark", timeout: 20)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "offline notice"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Stop reading"].tap()
    }

    func testReadingWithoutScanningPauseResumeAndRecap() {
        let app = launch(speech: Self.demoEnglish)
        app.buttons["readWithoutScanning"].tap()

        let center = app.descendants(matching: .any)["readingCenter"]
        XCTAssertTrue(center.waitForExistence(timeout: 5))
        waitFor(center, label: "Dog bark", or: "Thunder", timeout: 20)
        // The words heard so far show under the rings.
        let heard = app.staticTexts["heardLine"]
        XCTAssertTrue(heard.exists)
        XCTAssertTrue(heard.label.lowercased().contains("dog"), heard.label)

        app.buttons["Pause"].tap()
        waitFor(center, label: "Paused", timeout: 5)
        app.buttons["Resume"].tap()
        waitFor(center, label: "Listening", or: "Last sound", timeout: 5)

        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), 2)
        XCTAssertTrue(app.staticTexts["Dog bark"].exists)
        XCTAssertTrue(app.staticTexts["Thunder"].exists)

        app.buttons["recapDone"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))
    }

    func testPhotographBookReadTurnPagesAndRecap() throws {
        try requireLiveBackend()
        let app = launch(speech: Self.pageOne + " || " + Self.pageTwo, pages: [Self.pageOne, Self.pageTwo])

        // Both pages are photographed at once and prepared one by one.
        app.buttons["scanBook"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        waitFor(progress, label: "2 pages ready", timeout: 60)
        let firstCount = soundCount(in: app.buttons["pageRow1"])
        let secondCount = soundCount(in: app.buttons["pageRow2"])
        XCTAssertGreaterThanOrEqual(firstCount, 3, app.buttons["pageRow1"].label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "book ready"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Start reading"].tap()

        // Page 1, read through.
        let pageNumber = app.descendants(matching: .any)["pageNumber"].firstMatch
        waitFor(pageNumber, label: "Page 1 of 2", timeout: 10)
        let cues = app.descendants(matching: .any)["pageProgress"]
        // Every cue of page 1 played ("6 of 6"). The count can differ from the
        // one on the book page: page 1 is analysed again once the whole
        // book's overview is in, and the reading uses the newer plan.
        let allPlayed = NSPredicate(format: "label MATCHES %@", "^([0-9]+) of \\1( .*)?$")
        let pageOneDone = XCTWaiter().wait(for: [expectation(for: allPlayed, evaluatedWith: cues)], timeout: 45) == .completed
        XCTAssertTrue(pageOneDone, "Expected every cue of page 1 to play, got \"\(cues.exists ? cues.label : "<missing>")\"")
        let pageOneCount = number(in: cues)
        XCTAssertGreaterThanOrEqual(pageOneCount, 3, cues.label)
        // A parent turns the page after its last words, which follow the last cue.
        sleep(3)

        // Page 2: turned by hand, no scanning in between.
        app.buttons["Pause"].tap()
        app.buttons["Next page"].tap()
        waitFor(pageNumber, label: "Page 2 of 2", timeout: 5)
        XCTAssertFalse(app.buttons["Next page"].isHittable, "There's no page after the last")
        app.buttons["Resume"].tap()
        // Page 2's count is read now, from the plan the reading uses (it can
        // differ from the book page, like page 1's).
        let pageTwoCount = cues.exists
            ? cues.label.range(of: "(?<= of )[0-9]+", options: .regularExpression).flatMap { Int(cues.label[$0]) } ?? secondCount
            : secondCount
        if pageTwoCount > 0 {
            waitFor(cues, label: "\(pageTwoCount) of \(pageTwoCount)", timeout: 45)
        }

        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertEqual(number(in: app.descendants(matching: .any)["recapPages"]), 2)
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), pageOneCount + pageTwoCount)

        app.buttons["recapDone"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))
    }

    func testPagesFollowTheReading() throws {
        try requireLiveBackend()
        // Read straight through both pages without touching the phone.
        let app = launch(speech: Self.pageOne + " " + Self.pageTwo, pages: [Self.pageOne, Self.pageTwo])
        app.buttons["scanBook"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        waitFor(progress, label: "2 pages ready", timeout: 60)
        app.buttons["Start reading"].tap()

        let pageNumber = app.descendants(matching: .any)["pageNumber"].firstMatch
        waitFor(pageNumber, label: "Page 1 of 2", timeout: 10)
        XCTAssertTrue(app.descendants(matching: .any)["pageFollow"].firstMatch.label.contains("Following"))
        waitFor(pageNumber, label: "Page 2 of 2", timeout: 60)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "followed to page 2"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertEqual(number(in: app.descendants(matching: .any)["recapPages"]), 2)
    }

    func testBookGoesOnTheShelfAndOpensReadyToRead() throws {
        try requireLiveBackend()
        let app = launch(speech: Self.pageOne, pages: [Self.pageOne, Self.pageTwo])
        XCTAssertFalse(app.buttons["shelfBook"].exists, "An empty shelf isn't shown")
        app.buttons["scanBook"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        waitFor(progress, label: "2 pages ready", timeout: 60)
        app.buttons["Back"].tap()

        let shelfBook = app.buttons["shelfBook"].firstMatch
        XCTAssertTrue(shelfBook.waitForExistence(timeout: 5))
        XCTAssertTrue(shelfBook.label.contains("Suddenly a big grey wolf"), shelfBook.label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "bookshelf"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        // Opening it again: everything is ready at once, no photos.
        shelfBook.tap()
        waitFor(app.descendants(matching: .any)["bookProgress"], label: "2 pages ready", timeout: 3)
        app.buttons["Start reading"].tap()
        waitFor(app.descendants(matching: .any)["pageNumber"].firstMatch, label: "Page 1 of 2", timeout: 10)
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
    }

    /// A fresh ISBN each run, so the server has no plan for it yet.
    private func freshISBN() -> String {
        var digits = [9, 7, 8] + (0..<9).map { _ in Int.random(in: 0...9) }
        let sum = digits.enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        digits.append((10 - sum % 10) % 10)
        return digits.map(String.init).joined()
    }

    /// One family photographs the whole book with its barcode, which shares its plan.
    private func shareBook(isbn: String) {
        let app = launch(speech: Self.pageOne, pages: [Self.pageOne, Self.pageTwo], isbn: isbn)
        app.buttons["scanBook"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        waitFor(progress, label: "2 pages ready", timeout: 60)
        app.terminate()
    }

    func testOnlyTheCoverOfASharedBookIsEnoughToFollowIt() throws {
        try requireLiveBackend()
        let isbn = freshISBN()
        shareBook(isbn: isbn)

        // Another family, short on time, photographs only the cover and barcode.
        let app = launch(speech: Self.pageOne + " " + Self.pageTwo, isbn: isbn, cover: "The Big Grey Wolf")
        app.buttons["coverOnly"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 20))
        waitFor(progress, label: "2 pages ready", timeout: 10)
        XCTAssertTrue(app.staticTexts["bookISBN"].label.contains("2 of 2 pages ready-made"), app.staticTexts["bookISBN"].label)

        app.buttons["Start reading"].tap()
        let pageNumber = app.descendants(matching: .any)["pageNumber"].firstMatch
        waitFor(pageNumber, label: "Page 1 of 2", timeout: 10)
        let cues = app.descendants(matching: .any)["pageProgress"]
        waitFor(cues, label: "1 of", timeout: 30)
        waitFor(pageNumber, label: "Page 2 of 2", timeout: 60)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "cover only, shared"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
    }

    func testACoverNobodySharedGetsGuessedSoundsSaidToBeAGuess() throws {
        try requireLiveBackend()
        let app = launch(speech: "The little owl looked up at the dark night sky.", cover: "The Owl Who Was Afraid of the Dark")
        app.buttons["coverOnly"].tap()
        let prediction = app.descendants(matching: .any)["coverPrediction"]
        XCTAssertTrue(prediction.waitForExistence(timeout: 30))
        XCTAssertTrue(prediction.label.contains("guess"), prediction.label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "cover only, guessed"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Start reading"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["predictionNote"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
    }

    func testASecondFamilyGetsTheBookReadyMadeByISBN() throws {
        try requireLiveBackend()
        let isbn = freshISBN()

        // The first family: the barcode is found, the pages are analyzed and shared.
        var app = launch(speech: Self.pageOne, pages: [Self.pageOne, Self.pageTwo], isbn: isbn)
        app.buttons["scanBook"].tap()
        let progress = app.descendants(matching: .any)["bookProgress"]
        XCTAssertTrue(progress.waitForExistence(timeout: 10))
        waitFor(progress, label: "2 pages ready", timeout: 60)
        let isbnLine = app.staticTexts["bookISBN"]
        XCTAssertTrue(isbnLine.waitForExistence(timeout: 5))
        XCTAssertTrue(isbnLine.label.contains(isbn) && isbnLine.label.contains("next family"), isbnLine.label)
        app.terminate()

        // Another family (a fresh install) photographs the same book.
        app = launch(speech: Self.pageOne, pages: [Self.pageOne, Self.pageTwo], isbn: isbn)
        app.buttons["scanBook"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["bookProgress"].waitForExistence(timeout: 10))
        waitFor(app.descendants(matching: .any)["bookProgress"], label: "2 pages ready", timeout: 30)
        let shared = app.staticTexts["bookISBN"]
        XCTAssertTrue(shared.waitForExistence(timeout: 5))
        XCTAssertTrue(shared.label.contains("2 of 2 pages ready-made"), shared.label)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "shared plan"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        app.buttons["Start reading"].tap()
        let cues = app.descendants(matching: .any)["pageProgress"]
        waitFor(cues, label: "of", timeout: 10)
        XCTAssertFalse(cues.label.hasPrefix("0 of 0"), "The shared plan's cues are armed: \(cues.label)")
        app.buttons["Stop reading"].tap()
    }

    // MARK: - Three ways to read

    func testHomeComparesTheThreeWaysAndStartsOne() {
        let app = launch(speech: Self.demoEnglish)
        // Every page first, then the cover, and reading without photos last.
        let scan = app.buttons["scanBook"], cover = app.buttons["coverOnly"], noBook = app.buttons["readWithoutScanning"]
        XCTAssertTrue(scan.waitForExistence(timeout: 5))
        XCTAssertTrue(scan.label.contains("Best"), scan.label)
        XCTAssertTrue(cover.label.contains("Fastest"), cover.label)
        XCTAssertLessThan(scan.frame.minY, cover.frame.minY)
        XCTAssertLessThan(cover.frame.minY, noBook.frame.minY)
        XCTAssertTrue(app.staticTexts["Least effective: plays on keywords only, often a beat late"].exists)

        app.buttons["compareModes"].tap()
        XCTAssertTrue(app.staticTexts["Three ways to read"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["modesWholeBook"].exists)
        XCTAssertTrue(app.buttons["modesCover"].exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "three ways to read"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["modesNoBook"].tap()

        // The sheet closes and reading starts.
        let center = app.descendants(matching: .any)["readingCenter"]
        XCTAssertTrue(center.waitForExistence(timeout: 10))
        waitFor(center, label: "Dog bark", or: "Thunder", timeout: 20)
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
    }

    func testReadingWithoutPhotosSuggestsTheCoverAfterwards() {
        let app = launch(speech: Self.demoEnglish, cover: "The Rainy Day")
        app.buttons["readWithoutScanning"].tap()
        waitFor(app.descendants(matching: .any)["readingCenter"], label: "Dog bark", or: "Thunder", timeout: 20)
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Want it better next time?"].exists)
        let prompt = app.buttons["recapPhotographCover"]
        XCTAssertTrue(prompt.exists)
        prompt.tap()
        // Straight to photographing the cover.
        XCTAssertTrue(app.staticTexts["From the cover"].waitForExistence(timeout: 10))
    }

    func testACoverOnlyBookStaysOnTheShelfAndOpensWithoutAI() throws {
        try requireLiveBackend()
        let app = launch(speech: "The little owl looked up at the dark night sky.", cover: "The Owl Who Was Afraid of the Dark")
        app.buttons["coverOnly"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["coverPrediction"].waitForExistence(timeout: 30))
        app.buttons["Back"].tap()

        let book = app.buttons["shelfBook"].firstMatch
        XCTAssertTrue(book.waitForExistence(timeout: 5))
        XCTAssertTrue(book.label.contains("Cover only"), book.label)
        book.tap()
        // The guess was kept: shown at once.
        XCTAssertTrue(app.descendants(matching: .any)["coverPrediction"].waitForExistence(timeout: 2))
        app.buttons["Start reading"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["predictionNote"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["recapPhotographCover"].exists, "The cover is already photographed")
    }

    // MARK: - "That's wrong" and the recap

    func testAWrongSoundCanBeTurnedOffWithoutStoppingAndTheReadingRated() {
        let app = launch(speech: "Once upon a time the dog barked at the moon. Later that night the dog barked again, and thunder rolled.")
        app.buttons["readWithoutScanning"].tap()
        let wrong = app.buttons["wrongButton"]
        XCTAssertTrue(wrong.waitForExistence(timeout: 20))
        waitUntilHittable(wrong, timeout: 20)
        XCTAssertTrue(app.staticTexts["Just played: Dog bark"].exists)
        wrong.tap()

        XCTAssertTrue(app.staticTexts["“Dog bark” is wrong?"].waitForExistence(timeout: 5))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "that's wrong"
        screenshot.lifetime = .keepAlways
        add(screenshot)
        app.buttons["noSoundHere"].tap()

        // Reading went on underneath.
        let center = app.descendants(matching: .any)["readingCenter"]
        waitFor(center, label: "Thunder", timeout: 20)
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        XCTAssertEqual(number(in: app.descendants(matching: .any)["recapWrong"]), 1)
        app.buttons["rate4"].tap()
        XCTAssertEqual(app.buttons["rate4"].value as? String, "Chosen")
        let recap = XCTAttachment(screenshot: app.screenshot())
        recap.name = "recap"
        recap.lifetime = .keepAlways
        add(recap)
        app.buttons["recapDone"].tap()
        XCTAssertTrue(app.buttons["scanBook"].waitForExistence(timeout: 5))
    }

    func testAWrongSoundInABookIsRememberedForNextTime() throws {
        try requireLiveBackend()
        let app = launch(speech: Self.pageOne, pages: [Self.pageOne])
        app.buttons["scanBook"].tap()
        waitFor(app.descendants(matching: .any)["bookProgress"], label: "1 page ready", timeout: 60)
        app.buttons["Start reading"].tap()
        let wrong = app.buttons["wrongButton"]
        waitUntilHittable(wrong, timeout: 30)
        wrong.tap()
        let other = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'replaceWith_'")).firstMatch
        XCTAssertTrue(other.waitForExistence(timeout: 5), "Other sounds are offered")
        XCTAssertTrue(app.staticTexts["Only this book changes, on this phone."].exists)
        other.tap()
        app.buttons["Stop reading"].tap()
        XCTAssertTrue(app.staticTexts["The end."].waitForExistence(timeout: 5))
        let line = app.staticTexts["recapWrongLine"]
        XCTAssertTrue(line.exists)
        XCTAssertTrue(line.label.contains("plays there instead"), line.label)
        XCTAssertTrue(app.descendants(matching: .any)["recapFollowed"].label.contains("1/1"))
    }

    func testChineseReading() {
        let app = launch(speech: Self.demoChinese, appLanguage: "zh-Hans")
        // A Chinese phone reads Chinese books to begin with.
        XCTAssertTrue(app.buttons["朗读语言：简体中文"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["不拍书，直接读"].waitForExistence(timeout: 5))
        app.buttons["不拍书，直接读"].tap()

        let center = app.descendants(matching: .any)["readingCenter"]
        waitFor(center, label: "狗叫", or: "雷", timeout: 20)
        app.buttons["结束朗读"].tap()
        XCTAssertTrue(app.staticTexts["读完了"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), 2)
    }

    /// On an English phone, picking a reading language switches the whole
    /// app, at once and for the next launch; Settings can fix another one.
    func testPickingALanguageSwitchesTheApp() {
        let app = launch(appLanguage: "en")
        app.buttons["Reading language: English"].tap()
        app.buttons["Español"].tap()
        XCTAssertTrue(app.buttons["Leer sin fotografiar"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Read without photographing"].exists)

        app.buttons["Ajustes"].tap()
        XCTAssertTrue(app.navigationBars["Ajustes"].waitForExistence(timeout: 5))
        attach(app, "settings-es")
        app.buttons.containing(NSPredicate(format: "label BEGINSWITH %@", "Idioma de la app")).firstMatch.tap()
        app.buttons["Deutsch"].tap()
        XCTAssertTrue(app.navigationBars["Einstellungen"].waitForExistence(timeout: 5))
        app.swipeUp()
        attach(app, "settings-de")
        app.buttons["Fertig"].tap()
        XCTAssertTrue(app.buttons["Lesesprache: Español"].waitForExistence(timeout: 5), "Still reading Spanish")

        // The next reading language leaves the fixed app language alone.
        app.buttons["Lesesprache: Español"].tap()
        app.buttons["Français"].tap()
        XCTAssertTrue(app.buttons["Lesesprache: Français"].waitForExistence(timeout: 5))

        app.terminate()
        let again = XCUIApplication()
        again.launchArguments = ["-ui-testing", "-hasCompletedOnboarding", "YES"]
        again.launch()
        XCTAssertTrue(again.buttons["Lesesprache: Français"].waitForExistence(timeout: 10), "Remembered")
    }

    private func attach(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    /// Traditional Chinese UI, reading in Cantonese.
    func testCantoneseReadingInTraditionalChinese() {
        let app = launch(speech: "隻狗仔汪汪聲，天上面行雷，跟住落起雨嚟。", appLanguage: "zh-Hant")
        app.buttons["朗讀語言：繁體中文"].tap()
        app.buttons["粵語（廣東話）"].tap()
        XCTAssertTrue(app.buttons["不拍書，直接讀"].waitForExistence(timeout: 5))
        app.buttons["不拍書，直接讀"].tap()

        let center = app.descendants(matching: .any)["readingCenter"]
        waitFor(center, label: "狗叫", or: "雷", timeout: 20)
        app.buttons["結束朗讀"].tap()
        XCTAssertTrue(app.staticTexts["讀完了"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), 2)
    }

    /// Spanish UI, reading in Spanish: no keyword list yet, said plainly on
    /// the home screen, while reading and in the recap; the demo's starter
    /// words still play.
    func testSpanishReadingSaysItWaitsForAI() {
        let app = launch(speech: "El perro ladró, luego sonó un trueno y empezó a llover.", appLanguage: "es")
        XCTAssertTrue(app.buttons["Idioma de lectura: Español"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Menos eficaz en Español: aún no hay lista de palabras clave, así que la mayoría de los sonidos esperan a la IA y llegan tarde"].waitForExistence(timeout: 5))
        app.buttons["Leer sin fotografiar"].tap()

        XCTAssertTrue(app.staticTexts["noKeywordsNote"].waitForExistence(timeout: 5))
        let center = app.descendants(matching: .any)["readingCenter"]
        waitFor(center, label: "Ladrido", or: "Trueno", timeout: 20)
        app.buttons["Terminar la lectura"].tap()
        XCTAssertTrue(app.staticTexts["Fin."].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), 2)
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label BEGINSWITH %@", "En Español, si lees sin fotos")).firstMatch.exists)
    }

    /// Japanese UI, reading in Japanese (no spaces, kanji and kana).
    func testJapaneseReading() {
        let app = launch(speech: "犬がワンワンほえて、雷がゴロゴロ鳴って、雨が降ってきました。", appLanguage: "ja")
        XCTAssertTrue(app.buttons["読む言語：日本語"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["撮らずに読む"].waitForExistence(timeout: 5))
        app.buttons["撮らずに読む"].tap()

        let center = app.descendants(matching: .any)["readingCenter"]
        // Thunder is the sentence's last sound and may still be on its way
        // from the AI; ending before it leaves one sound in the recap.
        waitFor(center, label: "雷", timeout: 30)
        app.buttons["読み聞かせを終える"].tap()
        XCTAssertTrue(app.staticTexts["おしまい"].waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(number(in: app.descendants(matching: .any)["recapSounds"]), 2)
    }

    // MARK: - Helpers

    private func waitFor(_ element: XCUIElement, label first: String, or second: String? = nil, timeout: TimeInterval,
                         file: StaticString = #filePath, line: UInt = #line) {
        let format = second == nil ? "label CONTAINS %@" : "label CONTAINS %@ OR label CONTAINS %@"
        let predicate = NSPredicate(format: format, argumentArray: [first] + (second.map { [$0] } ?? []))
        let found = XCTWaiter().wait(for: [expectation(for: predicate, evaluatedWith: element)], timeout: timeout) == .completed
        XCTAssertTrue(found, "Expected \"\(first)\"\(second.map { " or \"\($0)\"" } ?? ""), got \"\(element.exists ? element.label : "<missing>")\"",
                      file: file, line: line)
    }

    private func waitUntilHittable(_ element: XCUIElement, timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
        // Shown (and enabled) once there's something to act on; asking a
        // hidden element whether it's hittable fails the test outright.
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isEnabled == true"), object: element)
        XCTAssertEqual(XCTWaiter().wait(for: [hittable], timeout: timeout), .completed, "\(element) never became tappable", file: file, line: line)
    }

    /// How many sounds a page row says it has ("Page 2: 5 sounds ready" → 5).
    private func soundCount(in element: XCUIElement) -> Int {
        guard element.exists, let range = element.label.range(of: "[0-9]+(?= sounds? ready)", options: .regularExpression) else { return 0 }
        return Int(element.label[range]) ?? 0
    }

    /// The first whole number in an element's label ("5 sounds ready" → 5).
    private func number(in element: XCUIElement) -> Int {
        guard element.exists, let range = element.label.range(of: "[0-9]+", options: .regularExpression) else { return -1 }
        return Int(element.label[range]) ?? -1
    }
}
