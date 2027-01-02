import XCTest
import Combine
@testable import PageChime

@MainActor
final class ReadingSessionViewModelTests: XCTestCase {
    private var speech: FakeSpeech!
    private var player: FakePlayer!
    private var llm: FakeLLM!
    private var cacheURL: URL!
    private var bookStore: BookStore!
    private var records: ReadingRecordStore!
    private var viewModel: ReadingSessionViewModel!
    private var catalog: FakeCatalog!
    private var prefetcher: FakePrefetcher!
    private var pages: FakePageAnalyzer!
    private var recognizer: FakeTextRecognizer!
    private var now = Date()

    override func setUp() async throws {
        speech = FakeSpeech()
        player = FakePlayer()
        llm = FakeLLM()
        catalog = FakeCatalog()
        prefetcher = FakePrefetcher()
        pages = FakePageAnalyzer()
        recognizer = FakeTextRecognizer()
        cacheURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("sound_cache_\(UUID().uuidString).json")
        bookStore = BookStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Books-\(UUID().uuidString)"))
        records = ReadingRecordStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Readings-\(UUID().uuidString)"))
        viewModel = ReadingSessionViewModel(
            speechService: speech,
            soundPlayer: player,
            llmService: llm,
            soundCache: SoundCache(fileURL: cacheURL),
            catalog: catalog,
            prefetcher: prefetcher,
            pageAnalyzer: pages,
            textRecognizer: recognizer,
            bookStore: bookStore,
            barcodeReader: RenderedBarcodeReader(),
            recordStore: records
        )
        viewModel.currentTime = { [unowned self] in self.now }

        viewModel.toggleListening()
        try await waitUntil { self.viewModel.state == .listening }
    }

    override func tearDown() async throws {
        llm.open()
        viewModel = nil
        try? FileManager.default.removeItem(at: cacheURL)
    }

    // MARK: - Tests

    func testKeywordPlaysImmediatelyWithoutWaitingForLLM() async throws {
        llm.close()
        speech.send("The frog")

        try await waitUntil { self.player.playedIDs.contains("frog_croak") }
        XCTAssertTrue(llm.calls.isEmpty, "Short text should not have reached the LLM yet")
    }

    func testNewSpeechDoesNotCancelInFlightLLMRequest() async throws {
        let first = "Something made a strange noise up in the attic"
        let second = first + " after that everybody stayed silent for some time"
        llm.responder = { text in
            text.contains("strange noise") ? .sounds([LLMSoundMatch(id: "owl_hoot", trigger: "strange noise")]) : .none
        }
        llm.close()

        speech.send(first)
        try await waitUntil { self.llm.calls.count == 1 }
        speech.send(second)
        try await waitUntil { self.llm.calls.count == 2 }

        llm.open()
        try await waitUntil { self.player.playedIDs.contains("owl_hoot") }
        XCTAssertEqual(llm.calls.last, String(second.dropFirst(first.count)),
                       "Second request should only contain the new text")
    }

    func testLLMDoesNotReplaySoundAlreadyPlayedByKeywordPath() async throws {
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "frog_croak", trigger: "frog")]) }
        llm.close()

        speech.send("The frog sat quietly by the pond all day")
        try await waitUntil { self.llm.calls.count == 1 }
        XCTAssertEqual(player.playedIDs.filter { $0 == "frog_croak" }.count, 1)

        now = now.addingTimeInterval(3.5) // past cooldown, not yet stale
        llm.open()
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }

        XCTAssertEqual(player.playedIDs.filter { $0 == "frog_croak" }.count, 1,
                       "LLM result must not replay a sound the keyword path already played")
    }

    /// Pausing or finishing gives the audio back, so the music a parent
    /// paused for the story carries on.
    func testStoppingGivesTheAudioBackToOtherApps() async throws {
        var released = 0
        viewModel.releaseAudio = { released += 1 }
        viewModel.pauseReading()
        XCTAssertEqual(released, 1)
        viewModel.resumeReading()
        try await waitUntil { self.viewModel.state == .listening }
        viewModel.endStory()
        XCTAssertEqual(released, 2)
    }

    /// Phrases heard while reading that the cache remembered are reading
    /// records too: "Delete all reading records" deletes them.
    func testDeletingReadingRecordsForgetsRememberedPhrases() async throws {
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "owl_hoot", trigger: "strange noise")]) }
        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.llm.calls.count == 1 }
        try await waitUntil(timeout: 4) { SoundCache(fileURL: self.cacheURL).count == 1 }

        viewModel.deleteReadingRecords()
        try await waitUntil(timeout: 2) { SoundCache(fileURL: self.cacheURL).count == 0 }
    }

    func testStaleLLMResultSkipsOneShotsButKeepsAmbience() async throws {
        llm.responder = { _ in
            .sounds([LLMSoundMatch(id: "owl_hoot", trigger: "strange noise"),
                     LLMSoundMatch(id: "forest_ambience", trigger: "attic")])
        }
        llm.close()

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.llm.calls.count == 1 }

        now = now.addingTimeInterval(5)
        llm.open()
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }

        XCTAssertTrue(player.playedIDs.contains("forest_ambience"))
        XCTAssertFalse(player.playedIDs.contains("owl_hoot"))
        XCTAssertNotNil(viewModel.analysisLogs.first { $0.method == .llm }?.note)
    }

    func testLLMFailureIsLoggedAsError() async throws {
        llm.error = URLError(.timedOut)

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .error } }
    }

    func testLLMSceneReplacesAmbienceAndPlaysOneShots() async throws {
        llm.responder = { _ in
            SoundAnalysis(
                sounds: [LLMSoundMatch(id: "thunder", trigger: "strange noise")],
                ambience: ["storm", "rain_light"]
            )
        }

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }

        XCTAssertEqual(player.sceneCalls.last, ["rain_light", "storm"])
        XCTAssertTrue(player.playedIDs.contains("thunder"))
    }

    func testNullAmbienceKeepsCurrentScene() async throws {
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "owl_hoot", trigger: "strange noise")]) }

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }

        XCTAssertTrue(player.sceneCalls.isEmpty)
    }

    func testLLMReceivesEarlierStoryAsContext() async throws {
        let first = "Something made a strange noise up in the attic"
        let second = first + " after that everybody stayed silent for some time"

        speech.send(first)
        try await waitUntil { self.llm.contexts.count == 1 }
        speech.send(second)
        try await waitUntil { self.llm.contexts.count == 2 }

        XCTAssertEqual(llm.contexts, ["", first])
    }

    func testCacheHitPlaysInstantlyAndStillAsksLLMForScene() async throws {
        llm.responder = { text in
            text.contains("strange noise") ? .sounds([LLMSoundMatch(id: "owl_hoot", trigger: "strange noise")]) : .none
        }
        let first = "Something made a strange noise up in the attic"
        speech.send(first)
        try await waitUntil { self.player.playedIDs.contains("owl_hoot") }

        llm.close()
        now = now.addingTimeInterval(5)
        speech.send(first + " and later another strange noise came from the stairs")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .cache } }

        XCTAssertEqual(player.playedIDs.filter { $0 == "owl_hoot" }.count, 2, "Cache should play without the LLM")
        try await waitUntil { self.llm.calls.count == 2 }
    }

    func testCloudLibrarySoundsArePlayedAndUnknownOnesIgnored() async throws {
        catalog.cloud["wolf_howl"] = SoundInfo(isAmbience: false, type: .animal, entity: "wolf", intensity: .normal)
        catalog.cloud["cave_drips"] = SoundInfo(isAmbience: true, type: .environment, entity: "cave", intensity: .normal)
        llm.responder = { _ in
            SoundAnalysis(
                sounds: [LLMSoundMatch(id: "wolf_howl", trigger: "strange noise"),
                         LLMSoundMatch(id: "not_a_sound", trigger: "attic")],
                ambience: ["cave_drips", "unknown_bed"]
            )
        }

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }

        XCTAssertEqual(player.playedIDs, ["wolf_howl"])
        XCTAssertEqual(player.sceneCalls.last, ["cave_drips"])
        XCTAssertEqual(viewModel.recentEffects.first { $0.soundID == "wolf_howl" }?.entity, "wolf")
    }

    func testUpcomingSoundsArePrefetched() async throws {
        catalog.cloud["wolf_growl"] = SoundInfo(isAmbience: false, type: .animal, entity: "wolf", intensity: .normal)
        llm.responder = { _ in
            SoundAnalysis(sounds: [], ambience: nil, upcoming: ["wolf_growl", "door_knock", "not_a_sound"])
        }

        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { !self.prefetcher.requested.isEmpty }

        XCTAssertEqual(prefetcher.requested, [["wolf_growl", "door_knock"]], "Unknown ids are not prefetched")
        XCTAssertTrue(player.playedIDs.isEmpty, "Upcoming sounds are not played")
        try await waitUntil { self.viewModel.analysisLogs.first?.note?.contains("prefetch: wolf_growl") == true }
    }

    func testLongTextAndCloudSoundNamesAreSentWithoutWaitingForAPause() async throws {
        catalog.names = ["wolf"]
        viewModel.segmentPolicy = { _ in SegmentPolicy(maxChars: 60, hotWordMinChars: 12, pauseTiers: [(5, 1)]) }

        speech.send("Then the fox came closer")
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(llm.calls.isEmpty, "Short text without a cloud sound waits for a pause")

        speech.send("Then the fox came closer and the wolf")
        try await waitUntil(timeout: 1) { self.llm.calls.count == 1 }

        let long = "Then the fox came closer and the wolf"
            + " walked slowly all the way along the river bank to the old mill"
        speech.send(long)
        try await waitUntil(timeout: 1) { self.llm.calls.count == 2 }
        XCTAssertEqual(llm.calls.last, String(long.dropFirst("Then the fox came closer and the wolf".count)))
    }

    func testShortFragmentWaitsForALongerPause() async throws {
        viewModel.segmentPolicy = { _ in
            SegmentPolicy(maxChars: 60, hotWordMinChars: 12, pauseTiers: [(0.1, 30), (0.3, 12), (0.6, 1)])
        }
        speech.send("And then")
        try await Task.sleep(nanoseconds: 450_000_000)
        XCTAssertTrue(llm.calls.isEmpty, "Eight characters are too few for the first two pauses")
        try await waitUntil(timeout: 2) { self.llm.calls == ["And then"] }

        speech.send("And then the rain stopped")
        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(llm.calls.count, 1, "17 new characters wait past the first pause")
        try await waitUntil(timeout: 2) { self.llm.calls.count == 2 }
    }

    // MARK: - Scanned Page

    private func addCloudWolfAndCave() {
        catalog.cloud["wolf_howl"] = SoundInfo(isAmbience: false, type: .animal, entity: "wolf", intensity: .normal)
        catalog.cloud["cave_drips"] = SoundInfo(isAmbience: true, type: .environment, entity: "cave", intensity: .normal)
    }

    func testScannedPagePlaysCueTheMomentItsPhraseIsRead() async throws {
        addCloudWolfAndCave()
        recognizer.text = "page text"
        pages.result = PageAnalysis(
            cues: [LLMSoundMatch(id: "wolf_howl", trigger: "the wolf howled at the moon"),
                   LLMSoundMatch(id: "cave_drips", trigger: "into the dark cave"),
                   LLMSoundMatch(id: "not_a_sound", trigger: "something")],
            ambience: ["forest_ambience"],
            upcoming: ["owl_hoot"]
        )
        await viewModel.prepareBook([UIImage()])

        XCTAssertEqual(viewModel.page?.status, .ready)
        XCTAssertEqual(viewModel.page?.cues.count, 2)
        XCTAssertEqual(prefetcher.requested.last, ["wolf_howl", "cave_drips", "forest_ambience", "owl_hoot"])
        XCTAssertEqual(player.sceneCalls.last, ["forest_ambience"], "The page's opening scene starts at once")
        XCTAssertTrue(speech.contextualStrings.contains("the wolf howled at the moon"))

        llm.close() // cues must not wait for the LLM
        speech.send("Far away the wolf howled at the moon")
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.method == .page && $0.soundIDs == ["wolf_howl"] })

        speech.send("Far away the wolf howled at the moon and ran into the dark cave")
        try await waitUntil(timeout: 0.5) { self.player.sceneCalls.last == ["cave_drips"] }

        now = now.addingTimeInterval(10)
        speech.send("Far away the wolf howled at the moon and ran into the dark cave. Again the wolf howled at the moon")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(player.playedIDs.filter { $0 == "wolf_howl" }.count, 1, "Each cue plays once per visit to the page")
    }

    func testLongCueStillFiresWhenItsFirstWordIsMisheard() async throws {
        addCloudWolfAndCave()
        recognizer.text = "page text"
        pages.result = PageAnalysis(
            cues: [LLMSoundMatch(id: "wolf_howl", trigger: "the grey wolf howled loudly")], ambience: nil, upcoming: []
        )
        await viewModel.prepareBook([UIImage()])
        llm.close()

        speech.send("then the gray wolf howled loudly")
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
    }

    func testPageProblemsAreShownPerPageAndCanBeRetried() async throws {
        recognizer.texts = ["  ", "The wolf howled", "The owl hooted"]
        pages.error = URLError(.timedOut)
        await viewModel.prepareBook([UIImage(), UIImage(), UIImage()])

        XCTAssertEqual(viewModel.bookPages.map(\.number), [1, 2, 3])
        XCTAssertEqual(viewModel.bookPages[0].status, .noText, "A page without words isn't sent to the server")
        guard case .failed = viewModel.bookPages[1].status else { return XCTFail("Expected failure, got \(viewModel.bookPages[1].status)") }
        XCTAssertTrue(viewModel.bookPages[1].canRetry)
        XCTAssertEqual(Set(pages.texts), ["The wolf howled", "The owl hooted"])
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.method == .error })

        pages.error = nil
        await viewModel.retryPage(2)
        XCTAssertEqual(viewModel.bookPages[1].status, .ready)

        viewModel.closeBook()
        XCTAssertTrue(viewModel.bookPages.isEmpty)
        XCTAssertNil(viewModel.page)
    }

    func testPhotoThatCantBeReadAsksForARetake() async throws {
        recognizer.error = PageTextError.unreadableImage
        await viewModel.prepareBook([UIImage()])
        guard case .failed = viewModel.bookPages[0].status else { return XCTFail("Expected failure") }
        XCTAssertFalse(viewModel.bookPages[0].canRetry, "Without its text, only a new photo helps")

        recognizer.error = nil
        recognizer.text = "The wolf howled"
        await viewModel.retakePage(1, with: UIImage())
        XCTAssertEqual(viewModel.bookPages[0].status, .ready)
        XCTAssertEqual(viewModel.bookPages.count, 1, "A retake replaces the page")
    }

    func testEachPhotoIsAPageAndPagesAreTurnedByHand() async throws {
        addCloudWolfAndCave()
        viewModel.beginStory()
        recognizer.texts = ["The wolf howled at the moon.", "Into the dark cave they went.", "The end."]
        pages.results = [
            "The wolf howled at the moon.": PageAnalysis(
                cues: [LLMSoundMatch(id: "wolf_howl", trigger: "the wolf howled at the moon")], ambience: ["forest_ambience"], upcoming: []
            ),
            "Into the dark cave they went.": PageAnalysis(
                cues: [LLMSoundMatch(id: "cave_drips", trigger: "into the dark cave")], ambience: nil, upcoming: []
            ),
        ]
        await viewModel.prepareBook([UIImage(), UIImage(), UIImage()])

        XCTAssertEqual(viewModel.bookPages.count, 3)
        XCTAssertEqual(viewModel.page?.number, 1)
        XCTAssertEqual(viewModel.story?.pages, 1)
        XCTAssertEqual(pages.contexts["Into the dark cave they went."], "The wolf howled at the moon.",
                       "Each page is analyzed with the page before it")

        llm.close()
        speech.send("The wolf howled at the moon")
        try await waitUntil(timeout: 0.5) { self.viewModel.firedCueCount == 1 }
        XCTAssertEqual(viewModel.story?.soundIDs.contains("wolf_howl"), true)

        viewModel.nextPage()
        XCTAssertEqual(viewModel.page?.number, 2)
        XCTAssertEqual(viewModel.firedCueCount, 0)
        XCTAssertEqual(viewModel.story?.pages, 2)
        speech.send("The wolf howled at the moon. Into the dark cave")
        try await waitUntil(timeout: 0.5) { self.player.sceneCalls.last == ["cave_drips"] }

        viewModel.nextPage()
        viewModel.nextPage()
        XCTAssertEqual(viewModel.page?.number, 3, "There's no page after the last")
        viewModel.previousPage()
        viewModel.previousPage()
        XCTAssertEqual(viewModel.page?.number, 1)
        XCTAssertEqual(player.sceneCalls.last, ["forest_ambience"], "Going back restores that page's scene")
        XCTAssertEqual(viewModel.story?.pages, 3)

        viewModel.resetStory()
        XCTAssertNil(viewModel.story)
        XCTAssertNil(viewModel.page)
    }

    func testPagesAreAnalyzedAFewAtATimeAndPageOneFirst() async throws {
        recognizer.texts = (1...7).map { "Page number \($0) text" }
        pages.delay = 50_000_000
        await viewModel.prepareBook(Array(repeating: UIImage(), count: 7))

        // Pages 1 and 2 start together, ahead of the rest.
        XCTAssertTrue(pages.texts.prefix(2).contains("Page number 1 text"), "\(pages.texts)")
        XCTAssertEqual(pages.texts.count, 7)
        XCTAssertLessThanOrEqual(pages.maxInFlight, BookPreparer.maxConcurrentAnalyses)
        XCTAssertGreaterThan(pages.maxInFlight, 1)
        XCTAssertTrue(viewModel.bookPages.allSatisfy { $0.status == .ready })
    }

    func testWholeBookIsLookedOverAndPagesAfterTheFirstTwoKnowTheStory() async throws {
        addCloudWolfAndCave()
        recognizer.texts = ["Once there was a wolf.", "The wolf howled.", "The end."]
        pages.overviewResult = BookOverview(brief: "Characters: wolf (wolf_howl).", sounds: ["wolf_howl", "made_up"])
        pages.overviewDelay = 200_000_000
        await viewModel.prepareBook(Array(repeating: UIImage(), count: 3))

        XCTAssertEqual(pages.overviewPages, [["Once there was a wolf.", "The wolf howled.", "The end."]])
        // Pages 1 and 2 don't wait for the overview; the rest know the story.
        // Then 1 and 2 are analyzed again, knowing it too.
        let story = "Characters: wolf (wolf_howl)."
        let overviews = pages.requests.map { "\($0.pageNumber ?? 0):\($0.overview)" }
        XCTAssertEqual(overviews.sorted(), ["1:", "1:" + story, "2:", "2:" + story, "3:" + story])
        XCTAssertEqual(Array(overviews.suffix(2)).sorted(), ["1:" + story, "2:" + story], "The second analyses come last")
        let second = try XCTUnwrap(pages.requests.first { $0.pageNumber == 2 })
        XCTAssertEqual(second.context, "Once there was a wolf.")
        XCTAssertEqual(second.next, "The end.")
        XCTAssertTrue(prefetcher.requested.contains(["wolf_howl"]), "The book's sounds download before reading; unknown ones are dropped")
        XCTAssertFalse(viewModel.isUnderstandingBook)
    }

    func testTheFirstPagesAreAnalyzedAgainKnowingTheBookForNextTime() async throws {
        let isbn = "9780306406157"
        let first = "Zibbo ran to the gate and waited."
        recognizer.texts = [first, "Then Zibbo saw the rain.", "The end."]
        pages.overviewResult = BookOverview(brief: "Characters: Zibbo, a dog (dog_bark).", sounds: ["dog_bark"])
        pages.overviewDelay = 200_000_000
        pages.results[first] = PageAnalysis(cues: [], ambience: nil, upcoming: [])
        pages.knowingBook[first] = PageAnalysis(cues: [LLMSoundMatch(id: "dog_bark", trigger: "Zibbo ran")], ambience: nil, upcoming: [])
        await viewModel.prepareBook([Self.photo(), Self.photo(), Self.photo(), try XCTUnwrap(UITestHooks.renderBarcode(isbn))])

        // The second analysis replaced the first, and the book on the shelf has it.
        XCTAssertEqual(viewModel.bookPages[0].cues.map(\.soundID), ["dog_bark"])
        XCTAssertTrue(viewModel.bookPages.allSatisfy { $0.status == .ready })
        let stored = try XCTUnwrap(bookStore.all().first)
        XCTAssertEqual(stored.pages[0].cues.map(\.soundID), ["dog_bark"])
        // Only analyses made knowing the book go into the shared plan.
        let pageOne = pages.requests.filter { $0.pageNumber == 1 }
        XCTAssertEqual(pageOne.map(\.isbn), [nil, isbn])
        XCTAssertEqual(pages.requests.filter { $0.pageNumber == 3 }.map(\.isbn), [isbn])
    }

    func testAFailedSecondAnalysisKeepsTheFirst() async throws {
        let first = "Zibbo ran to the gate and waited."
        recognizer.texts = [first, "Then Zibbo saw the rain.", "The end."]
        pages.overviewResult = BookOverview(brief: "Characters: Zibbo, a dog (dog_bark).", sounds: ["dog_bark"])
        pages.overviewDelay = 200_000_000
        pages.results[first] = PageAnalysis(cues: [LLMSoundMatch(id: "dog_bark", trigger: "the gate")], ambience: nil, upcoming: [])
        pages.errorKnowingBook = URLError(.timedOut)
        await viewModel.prepareBook(Array(repeating: Self.photo(), count: 3))

        XCTAssertEqual(pages.requests.filter { $0.pageNumber == 1 }.count, 2)
        XCTAssertEqual(viewModel.bookPages[0].status, .ready)
        XCTAssertEqual(viewModel.bookPages[0].cues.map(\.trigger), ["the gate"])
    }

    func testNoSecondAnalysisWithoutAnOverview() async throws {
        recognizer.texts = ["Zibbo ran to the gate.", "Then Zibbo saw the rain.", "The end."]
        pages.overviewError = URLError(.timedOut)
        await viewModel.prepareBook(Array(repeating: Self.photo(), count: 3))
        XCTAssertEqual(pages.requests.compactMap(\.pageNumber).sorted(), [1, 2, 3])
    }

    func testReadingCanStartBeforeTheWholeBookIsLookedOver() async throws {
        // Measured on the same pretend book, with and without starting early:
        // reading the text 30 ms a page, the overview 600 ms, a page 200 ms.
        func secondsToPageOne(early: Bool) async -> TimeInterval {
            let analyzer = FakePageAnalyzer()
            analyzer.delay = 200_000_000
            analyzer.overviewDelay = 600_000_000
            let text = FakeTextRecognizer()
            text.delay = 30_000_000
            text.texts = (1...12).map { "Page \($0): the wolf walked on through the woods." }
            let model = ReadingSessionViewModel(
                speechService: FakeSpeech(), soundPlayer: FakePlayer(), llmService: FakeLLM(),
                soundCache: SoundCache(fileURL: cacheURL), catalog: catalog, prefetcher: FakePrefetcher(),
                pageAnalyzer: analyzer, textRecognizer: text, bookStore: nil, barcodeReader: RenderedBarcodeReader()
            )
            model.startsPagesBeforeOverview = early
            let started = Date()
            var pageOne: TimeInterval?
            let watch = model.$bookPages.sink { pages in
                if pageOne == nil, pages.first?.status == .ready { pageOne = Date().timeIntervalSince(started) }
            }
            await model.prepareBook(Array(repeating: UIImage(), count: 12))
            watch.cancel()
            XCTAssertTrue(model.bookPages.allSatisfy { $0.status == .ready })
            XCTAssertEqual(analyzer.overviewPages.count, 1)
            return pageOne ?? .infinity
        }
        let before = await secondsToPageOne(early: false)
        let after = await secondsToPageOne(early: true)
        print("Page 1 ready after \(Int(before * 1000)) ms waiting for the overview, \(Int(after * 1000)) ms starting early")
        XCTAssertGreaterThan(before, 0.9)
        XCTAssertLessThan(after, before / 2)
    }

    func testTheFirstPagesStillUseASharedPlanBeforeBeingAnalyzed() async throws {
        let isbn = "9780306406157"
        let first = "Once upon a time a little wolf lived in the woods. Every night the wolf howled at the moon."
        pages.shared = SharedBookPlan(isbn: isbn, overview: nil, pages: [
            SharedBookPlan.Page(
                position: 1, fingerprint: Array(PlanHash.fingerprint(first, .english)), hasText: true,
                cues: [.init(id: "dog_bark", hash: PlanHash.fnv1a("the wolf howled at the moon"), len: 6, pos: 0.7)],
                ambience: nil, elements: [], arrival: nil, upcoming: [], matches: 1
            ),
        ])
        recognizer.texts = [first, "The end of the story, and goodnight."]
        await viewModel.prepareBook([Self.photo(), Self.photo(), try XCTUnwrap(UITestHooks.renderBarcode(isbn))])
        XCTAssertTrue(viewModel.bookPages[0].isShared)
        XCTAssertEqual(pages.requests.compactMap(\.pageNumber), [2], "Page 1 came from the shared plan, not the AI")
    }

    func testRecognitionHearsTheWholeBooksNamesAndThePagesWords() async throws {
        recognizer.texts = RecognitionHintsTests.story
        await viewModel.prepareBook(Array(repeating: Self.photo(), count: 3))
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        let hints = speech.contextualStrings
        XCTAssertLessThanOrEqual(hints.count, RecognitionHints.limit)
        // Names from every page, page 3's too, come first.
        XCTAssertTrue(Array(hints.prefix(8)).contains("quoggle"), "\(hints.prefix(8))")
        XCTAssertTrue(hints.contains("Zibbo the glimmerwump lived"), "Page 1's own words")
        XCTAssertTrue(hints.contains("Every morning Zibbo hummed"), "…and the next page's")
        XCTAssertFalse(hints.contains("One rainy day a quoggle"), "Not yet page 3's phrases")

        viewModel.showPage(2)
        XCTAssertTrue(speech.contextualStrings.contains("One rainy day a quoggle"), "Turning the page brings the next one's words")
        viewModel.endStory()
    }

    func testPagesAreStillAnalyzedWhenTheOverviewFails() async throws {
        recognizer.texts = ["Page one words.", "Page two words."]
        pages.overviewError = URLError(.timedOut)
        await viewModel.prepareBook([UIImage(), UIImage()])

        XCTAssertEqual(pages.requests.map(\.overview), ["", ""])
        XCTAssertTrue(viewModel.bookPages.allSatisfy { $0.status == .ready })
    }

    func testPicturePagesAreAnalyzedAndPlayTheirSoundOnArrival() async throws {
        addCloudWolfAndCave()
        recognizer.texts = ["The wolf walked into the night.", ""]
        pages.results = [
            "The wolf walked into the night.": PageAnalysis(cues: [], ambience: nil, upcoming: [], elements: ["owl_hoot"]),
            "": PageAnalysis(cues: [], ambience: ["cave_drips"], upcoming: [], elements: [], arrival: "wolf_howl"),
        ]
        await viewModel.prepareBook([Self.photo(), Self.photo()])

        XCTAssertEqual(pages.requests.count, 2, "A page without words is analyzed for its picture")
        XCTAssertTrue(pages.requests.allSatisfy { $0.picture != nil })
        let jpeg = try XCTUnwrap(pages.requests.first?.picture)
        let image = try XCTUnwrap(UIImage(data: jpeg))
        XCTAssertLessThanOrEqual(max(image.size.width, image.size.height), PagePicture.maxEdge)
        XCTAssertEqual(viewModel.bookPages[0].elements, ["owl_hoot"])
        XCTAssertEqual(viewModel.bookPages[1].status, .ready)
        XCTAssertEqual(viewModel.bookPages[1].arrival, "wolf_howl")
        XCTAssertNil(viewModel.bookPages[0].arrival)

        llm.close()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        XCTAssertTrue(prefetcher.requested.flatMap { $0 }.contains("owl_hoot"), "Drawn things are downloaded ahead")
        viewModel.nextPage()
        XCTAssertEqual(player.playedIDs.last, "wolf_howl", "Turning to a picture-only page plays its sound")
        XCTAssertEqual(viewModel.sceneIDs, ["cave_drips"], "Its scene comes from the picture")
        viewModel.endStory()
    }

    func testPicturesStayOnThePhoneWhenTurnedOff() async throws {
        viewModel.analyzesPictures = false
        defer { viewModel.analyzesPictures = true }
        recognizer.texts = ["Words on the page.", ""]
        await viewModel.prepareBook([Self.photo(), Self.photo()])

        XCTAssertEqual(pages.requests.count, 1)
        XCTAssertNil(pages.requests.first?.picture)
        XCTAssertEqual(viewModel.bookPages[1].status, .noText)
    }

    func testBookDownloadProgressCountsTheBooksSounds() async throws {
        addCloudWolfAndCave()
        prefetcher.onDevice = ["cave_drips"]
        recognizer.texts = ["The wolf howled in the cave."]
        pages.result = PageAnalysis(
            cues: [LLMSoundMatch(id: "wolf_howl", trigger: "The wolf howled")], ambience: ["cave_drips"], upcoming: []
        )
        await viewModel.prepareBook([UIImage()])
        XCTAssertEqual(viewModel.bookDownloads, BookDownloads(ready: 1, total: 2))
        XCTAssertFalse(BookProgress(viewModel.bookPages, downloads: viewModel.bookDownloads).isDone)

        prefetcher.onDevice = ["cave_drips", "wolf_howl"]
        NotificationCenter.default.post(name: SoundLibrary.didDownload, object: nil)
        try await waitUntil { self.viewModel.bookDownloads == BookDownloads(ready: 2, total: 2) }
    }

    private static func photo() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 1200, height: 1600)).image { context in
            UIColor.orange.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1200, height: 1600))
        }
    }

    // MARK: - Following the reading

    private static let followBook = [
        "Once upon a time a little wolf lived in the woods. Every night the wolf howled at the moon.",
        "One day the wolf walked into the dark cave and sat down by the water.",
        "",
        "In the morning the sun came up and the birds began to sing.",
    ]

    private func prepareFollowBook() async {
        addCloudWolfAndCave()
        recognizer.texts = Self.followBook
        pages.results = [
            Self.followBook[0]: PageAnalysis(cues: [LLMSoundMatch(id: "wolf_howl", trigger: "the wolf howled at the moon")], ambience: nil, upcoming: []),
            Self.followBook[1]: PageAnalysis(cues: [LLMSoundMatch(id: "cave_drips", trigger: "into the dark cave")], ambience: nil, upcoming: []),
            Self.followBook[3]: PageAnalysis(cues: [LLMSoundMatch(id: "bird_chirp", trigger: "the birds began to sing")], ambience: nil, upcoming: []),
        ]
        await viewModel.prepareBook([Self.photo(), Self.photo(), Self.photo(), Self.photo()])
        // Page 3 is pictures only: the fake analyzer gives it a sound for arriving.
        llm.close()
    }

    /// Sends `text` to the transcript a word at a time.
    private func say(_ text: String, after transcript: inout String) {
        for word in text.split(separator: " ") {
            transcript += (transcript.isEmpty ? "" : " ") + word
            speech.send(transcript)
        }
    }

    // MARK: - Reading record and "that's wrong"

    func testTheReadingIsRecordedOnThisPhoneAndRated() async throws {
        await prepareFollowBook()
        let bookID = try XCTUnwrap(viewModel.openBookID)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        now += 30
        say(Self.followBook[1], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.page?.number == 2 }
        viewModel.endStory()

        let record = try XCTUnwrap(records.all().first)
        XCTAssertEqual(record.bookID, bookID)
        XCTAssertEqual(record.mode, .wholeBook)
        XCTAssertEqual(record.pageCount, 4)
        XCTAssertTrue(record.heard.map(\.text).joined(separator: " ").contains("the wolf howled at the moon"), "\(record.heard)")
        let howl = try XCTUnwrap(record.played.first { $0.soundID == "wolf_howl" })
        XCTAssertEqual(howl.source, .page)
        XCTAssertEqual(howl.trigger, "the wolf howled at the moon")
        XCTAssertEqual(howl.page, 1)
        XCTAssertEqual(record.pageEvents.map(\.kind), [.followed])
        XCTAssertEqual(record.pageEvents.first?.page, 2)
        XCTAssertEqual(viewModel.lastRecord?.id, record.id)

        viewModel.rate(4)
        XCTAssertEqual(records.all().first?.rating, 4)
        XCTAssertEqual(viewModel.lastRecord?.rating, 4)

        // Removing the book removes its readings.
        viewModel.deleteBook(bookID)
        XCTAssertTrue(records.all().isEmpty)
    }

    func testASoundMarkedWrongNeverPlaysThereAgainInThisBook() async throws {
        await prepareFollowBook()
        let bookID = try XCTUnwrap(viewModel.openBookID)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.lastPlayed?.soundID == "wolf_howl" }
        let howl = try XCTUnwrap(viewModel.lastPlayed)
        XCTAssertEqual(howl.trigger, "the wolf howled at the moon")

        let others = viewModel.alternatives(to: howl)
        XCTAssertFalse(others.isEmpty)
        XCTAssertFalse(others.contains("wolf_howl"))
        XCTAssertLessThanOrEqual(others.count, 4)

        viewModel.markWrong(howl, replacement: nil)
        XCTAssertEqual(viewModel.markedWrong.count, 1)
        viewModel.endStory()
        XCTAssertEqual(viewModel.lastRecord?.wrong.first?.soundID, "wolf_howl")
        XCTAssertEqual(bookStore.book(bookID)?.feedback?.first?.page, 1)

        // Another night, the same book: silent there, the rest as before.
        viewModel.resetStory()
        player.clear()
        viewModel.openStoredBook(bookID)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        transcript = ""
        say(Self.followBook[0] + " " + Self.followBook[1], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.sceneCalls.last == ["cave_drips"] }
        XCTAssertFalse(player.playedIDs.contains("wolf_howl"))
        viewModel.endStory()
    }

    func testAnotherSoundChosenPlaysInsteadFromThenOn() async throws {
        await prepareFollowBook()
        let bookID = try XCTUnwrap(viewModel.openBookID)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.lastPlayed?.soundID == "wolf_howl" }
        viewModel.markWrong(try XCTUnwrap(viewModel.lastPlayed), replacement: "dog_bark")
        XCTAssertEqual(player.playedIDs.last, "dog_bark", "The choice plays once at once, to hear it")
        viewModel.endStory()

        viewModel.resetStory()
        player.clear()
        viewModel.openStoredBook(bookID)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("dog_bark") }
        XCTAssertFalse(player.playedIDs.contains("wolf_howl"))
        XCTAssertEqual(viewModel.lastPlayed?.source, .replacement)
        viewModel.endStory()
        XCTAssertTrue(viewModel.lastRecord?.played.contains { $0.soundID == "dog_bark" && $0.source == .replacement } ?? false)
    }

    func testWithoutABookAWrongSoundIsSilencedForThisReadingOnly() async throws {
        viewModel.toggleListening()
        viewModel.closeBook()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say("the dog barked", after: &transcript)
        try await waitUntil(timeout: 1) { self.viewModel.lastPlayed?.soundID == "dog_bark" }
        let bark = try XCTUnwrap(viewModel.lastPlayed)
        XCTAssertEqual(bark.source, .keyword)
        XCTAssertNil(bark.page)
        viewModel.markWrong(bark, replacement: nil)
        now += 60
        say("and then the dog barked again", after: &transcript)
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(player.playedIDs.filter { $0 == "dog_bark" }.count, 1)
        viewModel.endStory()
        XCTAssertEqual(records.all().first?.mode, .noBook)

        viewModel.resetStory()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        transcript = ""
        say("the dog barked", after: &transcript)
        try await waitUntil(timeout: 1) { self.player.playedIDs.filter { $0 == "dog_bark" }.count == 2 }
        viewModel.endStory()
    }

    func testRecordsAreKeptAMonthAtMost() throws {
        let store = ReadingRecordStore(directory: FileManager.default.temporaryDirectory.appendingPathComponent("Readings-\(UUID().uuidString)"))
        let old = ReadingRecord(id: UUID(), mode: .noBook, language: .english, startedAt: now.addingTimeInterval(-31 * 24 * 3600), pageCount: 0)
        store.save(old, now: now)
        XCTAssertTrue(store.all().isEmpty)
        for minute in 0..<(ReadingRecordStore.keepAtMost + 3) {
            store.save(ReadingRecord(id: UUID(), mode: .noBook, language: .english, startedAt: now.addingTimeInterval(Double(minute) * 60), pageCount: 0), now: now)
        }
        XCTAssertEqual(store.all().count, ReadingRecordStore.keepAtMost)
        store.removeAll()
    }

    func testReadingStraightOnTurnsThePageAndPlaysItsCue() async throws {
        await prepareFollowBook()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        XCTAssertEqual(viewModel.page?.number, 1)

        say("One day the wolf walked into the dark cave", after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.sceneCalls.last == ["cave_drips"] }
        XCTAssertEqual(viewModel.page?.number, 2, "The page follows the reading")
        XCTAssertEqual(viewModel.autoTurnedTo, 2)
        XCTAssertEqual(viewModel.firedCueCount, 1, "The cue that turned the page counts on its page")
        XCTAssertEqual(viewModel.story?.pages, 2)
        viewModel.endStory()
    }

    func testTheNextPagesCueWaitsUntilThisPageIsMostlyRead() async throws {
        await prepareFollowBook()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        var transcript = ""
        // A parent jumping in with the next page's words right away is
        // more likely talking than turning.
        say("Once upon a time look into the dark cave", after: &transcript)
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(viewModel.page?.number, 1)
        XCTAssertFalse(player.sceneCalls.contains(["cave_drips"]))
        viewModel.endStory()
    }

    func testAPicturePageIsReachedAfterAPauseAndPlaysItsArrivalSound() async throws {
        pages.result = PageAnalysis(cues: [], ambience: nil, upcoming: [], arrival: "owl_hoot")
        await prepareFollowBook()
        viewModel.picturePagePause = 0.1
        viewModel.showPage(2)
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        var transcript = ""
        say(Self.followBook[1], after: &transcript)
        try await waitUntil(timeout: 1) { self.viewModel.page?.number == 3 }
        XCTAssertEqual(player.playedIDs.last, "owl_hoot", "Turning to a picture page plays its sound")

        // Reading the next page's words goes on to it.
        say("In the morning the sun came up and", after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.page?.number == 4 }
        viewModel.endStory()
    }

    func testTalkingAboutThePicturesIsShownAsLostAndPickingAPageFixesIt() async throws {
        await prepareFollowBook()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        var transcript = ""
        say("look at him can you see the little fellow there he is hiding behind that tree do you think he is cold tonight", after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.isPageLost }

        viewModel.showPage(2)
        XCTAssertFalse(viewModel.isPageLost)
        say("One day the wolf walked into the dark cave", after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.sceneCalls.last == ["cave_drips"] }
        XCTAssertEqual(viewModel.page?.number, 2)
        viewModel.endStory()
    }

    // MARK: - Bookshelf

    func testAPreparedBookGoesOnTheShelfAndOpensAgainWithoutPhotosOrAI() async throws {
        await prepareFollowBook()
        XCTAssertEqual(viewModel.shelf.count, 1)
        let stored = try XCTUnwrap(viewModel.shelf.first)
        XCTAssertEqual(stored.title, "Once upon a time a little wolf lived in…")
        XCTAssertEqual(stored.pages.count, 4)
        XCTAssertEqual(stored.pages[0].cues.map(\.soundID), ["wolf_howl"])
        let analyzed = pages.requests.count

        viewModel.resetStory()
        XCTAssertNil(viewModel.page)
        viewModel.openStoredBook(stored.id)
        XCTAssertEqual(pages.requests.count, analyzed, "No AI for a book on the shelf")
        XCTAssertEqual(viewModel.bookPages.map(\.status), [.ready, .ready, .ready, .ready])
        XCTAssertEqual(viewModel.page?.number, 1)
        XCTAssertEqual(viewModel.openBookID, stored.id)

        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        XCTAssertNotNil(viewModel.shelf.first?.lastReadAt, "Reading it moves it to the front of the shelf")
        viewModel.endStory()

        viewModel.renameBook(stored.id, to: "  Little Wolf  ")
        XCTAssertEqual(viewModel.shelf.first?.title, "Little Wolf")
        viewModel.deleteBook(stored.id)
        XCTAssertTrue(viewModel.shelf.isEmpty)
    }

    func testReadingTheBookAsksTheAINothingButTalkingAboutItDoes() async throws {
        await prepareFollowBook()
        llm.open()
        viewModel.segmentPolicy = { _ in SegmentPolicy(maxChars: 30, hotWordMinChars: .max, pauseTiers: [(0.05, 1)]) }
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }

        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(llm.calls, [], "The page's own plan covers its words")
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.note == "from the book: no live analysis" })

        say("oh look at that funny little hat he is wearing today", after: &transcript)
        try await waitUntil(timeout: 1) { !self.llm.calls.isEmpty }
        XCTAssertTrue(llm.calls.joined(separator: " ").contains("funny little hat"), "What's said off the page is analyzed")
        viewModel.endStory()
    }

    // MARK: - Shared plans

    func testABookWithABarcodeUsesTheSharedPlanAndAnalyzesOnlyPagesItLacks() async throws {
        addCloudWolfAndCave()
        let isbn = "9780306406157"
        let first = "Once upon a time a little wolf lived in the woods. Every night the wolf howled at the moon."
        let missing = "One day the wolf walked into the dark cave and sat down by the water."
        pages.shared = SharedBookPlan(isbn: isbn, overview: .init(brief: "Characters: wolf (wolf_howl).", sounds: ["wolf_howl"]), pages: [
            SharedBookPlan.Page(
                position: 1, fingerprint: Array(PlanHash.fingerprint(first, .english)), hasText: true,
                cues: [.init(id: "wolf_howl", hash: PlanHash.fnv1a("the wolf howled at the moon"), len: 6, pos: 0.7)],
                ambience: ["forest_ambience"], elements: [], arrival: nil, upcoming: [], matches: 3
            ),
        ])
        recognizer.texts = [first, missing]
        let barcode = try XCTUnwrap(UITestHooks.renderBarcode(isbn))
        await viewModel.prepareBook([Self.photo(), Self.photo(), barcode])

        XCTAssertEqual(viewModel.bookISBN, isbn)
        XCTAssertEqual(viewModel.bookPages.count, 2, "The barcode photo isn't a page")
        XCTAssertEqual(pages.sharedLookups, [isbn])
        XCTAssertTrue(viewModel.bookPages[0].isShared)
        XCTAssertEqual(viewModel.bookPages[0].cues.map(\.trigger), ["the wolf howled at the moon"])
        XCTAssertEqual(viewModel.bookPages[0].ambience, ["forest_ambience"])
        XCTAssertEqual(pages.requests.map(\.text), [missing], "Only the page the plan lacks is analyzed")
        XCTAssertEqual(pages.requests.first?.isbn, isbn, "…and it goes into the shared plan")
        XCTAssertTrue(pages.overviewPages.isEmpty, "The shared overview is used")
        XCTAssertEqual(pages.requests.first?.overview, "Characters: wolf (wolf_howl).")
        XCTAssertEqual(viewModel.shelf.first?.isbn, isbn)

        llm.close()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(first, after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        viewModel.endStory()
    }

    // MARK: - Cover only

    func testOnlyTheCoverOfASharedBookIsEnoughToFollowAndPlayIt() async throws {
        addCloudWolfAndCave()
        let isbn = "9780306406157"
        let shared = Self.followBook.enumerated().map { index, text in
            SharedBookPlan.Page(
                position: index + 1, fingerprint: Array(PlanHash.fingerprint(text, .english)), hasText: !text.isEmpty,
                cues: index == 1 ? [.init(id: "cave_drips", hash: PlanHash.fnv1a("into the dark cave"), len: 4, pos: 0.4)]
                    : index == 0 ? [.init(id: "wolf_howl", hash: PlanHash.fnv1a("the wolf howled at the moon"), len: 6, pos: 0.7)] : [],
                ambience: nil, elements: [], arrival: index == 2 ? "owl_hoot" : nil, upcoming: [], matches: 2
            )
        }
        pages.shared = SharedBookPlan(isbn: isbn, overview: nil, pages: shared)
        recognizer.texts = ["Little Wolf\nby Someone"]
        await viewModel.prepareFromCover([Self.photo(), try XCTUnwrap(UITestHooks.renderBarcode(isbn))])

        XCTAssertNil(viewModel.coverState)
        XCTAssertEqual(viewModel.bookPages.count, 4)
        XCTAssertTrue(viewModel.bookPages.allSatisfy { $0.status == .ready && $0.isShared && $0.text.isEmpty })
        XCTAssertTrue(pages.requests.isEmpty && pages.predictions.isEmpty, "No AI at all")
        XCTAssertEqual(viewModel.shelf.first?.title, "Little Wolf")

        llm.close()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        var transcript = ""
        say(Self.followBook[0], after: &transcript)
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }
        say("One day the wolf walked into the dark cave", after: &transcript)
        try await waitUntil(timeout: 0.5) { self.viewModel.page?.number == 2 && self.player.sceneCalls.last == ["cave_drips"] }
        viewModel.endStory()
    }

    func testACoverNobodySharedGetsGuessedSoundsSaidToBeAGuess() async throws {
        pages.prediction = CoverPrediction(sounds: ["owl_hoot", "made_up"], ambience: ["night_ambience"])
        recognizer.texts = ["The Owl Who Was Afraid of the Dark"]
        await viewModel.prepareFromCover([Self.photo()])

        XCTAssertEqual(viewModel.coverState, .prediction(title: "The Owl Who Was Afraid of the Dark", sounds: ["owl_hoot"], ambience: ["night_ambience"]))
        XCTAssertEqual(pages.predictions.first?.title, "The Owl Who Was Afraid of the Dark")
        XCTAssertNotNil(pages.predictions.first?.picture, "The cover picture helps the guess")
        XCTAssertTrue(prefetcher.requested.contains(["night_ambience", "owl_hoot"]))
        XCTAssertTrue(viewModel.bookPages.isEmpty)
        XCTAssertTrue(viewModel.isReadingGuessedSounds)

        llm.close()
        viewModel.toggleListening() // setUp started listening; start afresh, as from the cover screen
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening && !self.viewModel.sceneIDs.isEmpty }
        XCTAssertEqual(viewModel.sceneIDs, ["night_ambience"], "The guessed setting plays from the start")
        viewModel.endStory()
    }

    func testAfterAnErrorTheReadingCanBeTriedAgainKeepingTheStory() async throws {
        speech.onStateChange?(.error("Speech recognition stopped responding."))
        try await waitUntil { self.viewModel.needsRetry }
        viewModel.pauseReading()
        XCTAssertFalse(viewModel.isPaused, "Pausing does nothing in an error; the button tries again instead")

        viewModel.retryListening()
        try await waitUntil { self.viewModel.state == .listening }
        XCTAssertFalse(viewModel.needsRetry)
        viewModel.endStory()
    }

    func testOnceTheMicrophoneIsAllowedTheReadingStarts() async throws {
        viewModel.endStory()
        try await waitUntil { self.viewModel.state == .ready }
        speech.granted = false
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .permissionRequired }

        viewModel.retryListening()
        try await waitUntil { self.viewModel.state == .permissionRequired }
        speech.granted = true
        viewModel.retryListening()
        try await waitUntil { self.viewModel.state == .listening }
        viewModel.endStory()
    }

    /// The reader went back from the cover and opened a book on the shelf
    /// while the cover was still being looked at: the late answer is dropped.
    func testALateCoverAnswerDoesntTakeOverTheBookOpenedMeanwhile() async throws {
        pages.prediction = CoverPrediction(sounds: ["owl_hoot"], ambience: ["night_ambience"])
        recognizer.texts = ["The Owl Who Was Afraid of the Dark"]
        await viewModel.prepareFromCover([Self.photo()])
        let onShelf = try XCTUnwrap(viewModel.shelf.first)
        viewModel.resetStory()

        pages.prediction = CoverPrediction(sounds: ["dog_bark"], ambience: [])
        pages.predictionDelay = 300_000_000
        recognizer.texts = ["A Dog Called Pip"]
        let late = Task { await self.viewModel.prepareFromCover([Self.photo()]) }
        try await waitUntil { self.pages.predictions.count == 2 }
        viewModel.openStoredBook(onShelf.id)

        let current = await late.value
        XCTAssertFalse(current)
        XCTAssertEqual(viewModel.openBookID, onShelf.id, "The book opened meanwhile stays open")
        XCTAssertEqual(viewModel.coverState, .prediction(title: onShelf.title, sounds: ["owl_hoot"], ambience: ["night_ambience"]))
        XCTAssertEqual(viewModel.shelf.count, 1, "The late guess isn't shelved")
    }

    func testACoverOnlyBookGoesOnTheShelfAndOpensWithoutAI() async throws {
        pages.prediction = CoverPrediction(sounds: ["owl_hoot"], ambience: ["night_ambience"])
        recognizer.texts = ["The Owl Who Was Afraid of the Dark"]
        await viewModel.prepareFromCover([Self.photo()])

        let stored = try XCTUnwrap(viewModel.shelf.first)
        XCTAssertTrue(stored.isCoverOnly)
        XCTAssertEqual(stored.title, "The Owl Who Was Afraid of the Dark")
        XCTAssertEqual(stored.coverGuess, CoverGuess(sounds: ["owl_hoot"], ambience: ["night_ambience"]))
        XCTAssertEqual(viewModel.readingMode, .cover)

        viewModel.resetStory()
        viewModel.openStoredBook(stored.id)
        XCTAssertEqual(pages.predictions.count, 1, "No AI for a book on the shelf")
        XCTAssertEqual(viewModel.coverState, .prediction(title: stored.title, sounds: ["owl_hoot"], ambience: ["night_ambience"]))
        XCTAssertEqual(viewModel.openBookID, stored.id)
        XCTAssertTrue(viewModel.bookPages.isEmpty)
    }

    func testPhotographingEveryPageTurnsACoverOnlyBookIntoTheWholeBook() async throws {
        pages.prediction = CoverPrediction(sounds: ["owl_hoot"], ambience: [])
        recognizer.texts = ["Little Owl", "The owl hooted.", "The end."]
        await viewModel.prepareFromCover([Self.photo()])
        let id = try XCTUnwrap(viewModel.openBookID)

        // From the cover screen: "photograph every page instead".
        await viewModel.prepareBook([Self.photo(), Self.photo()])
        XCTAssertEqual(viewModel.shelf.count, 1, "The same book, not a second one")
        let stored = try XCTUnwrap(viewModel.shelf.first)
        XCTAssertEqual(stored.id, id)
        XCTAssertFalse(stored.isCoverOnly)
        XCTAssertEqual(stored.pages.count, 2)
        XCTAssertEqual(stored.title, "Little Owl", "Named from its cover")
    }

    func testTheCoverOfABookOnTheShelfOpensIt() async throws {
        let isbn = "9780306406157"
        recognizer.texts = ["Once upon a time a little wolf lived in the woods.", "The end of the story."]
        await viewModel.prepareBook([Self.photo(), Self.photo(), try XCTUnwrap(UITestHooks.renderBarcode(isbn))])
        let id = try XCTUnwrap(viewModel.shelf.first?.id)
        let analyzed = pages.requests.count
        viewModel.resetStory()

        recognizer.texts = ["Little Wolf"]
        await viewModel.prepareFromCover([Self.photo(), try XCTUnwrap(UITestHooks.renderBarcode(isbn))])
        XCTAssertEqual(viewModel.openBookID, id)
        XCTAssertEqual(viewModel.bookPages.count, 2)
        XCTAssertNil(viewModel.coverState)
        XCTAssertEqual(pages.requests.count, analyzed)
        XCTAssertTrue(pages.predictions.isEmpty && pages.sharedLookups.count == 1, "No AI, and no second look-up")
    }

    func testTheStoryRemembersHowTheBookWasKnown() async throws {
        viewModel.toggleListening()
        viewModel.startReading()
        XCTAssertEqual(viewModel.story?.mode, .noBook)
        viewModel.resetStory()

        recognizer.texts = ["The owl hooted.", "The end."]
        await viewModel.prepareBook([Self.photo(), Self.photo()])
        viewModel.startReading()
        XCTAssertEqual(viewModel.story?.mode, .wholeBook)
        viewModel.resetStory()

        pages.prediction = CoverPrediction(sounds: ["owl_hoot"], ambience: [])
        recognizer.texts = ["Little Owl"]
        await viewModel.prepareFromCover([Self.photo()])
        viewModel.startReading()
        XCTAssertEqual(viewModel.story?.mode, .cover)
        viewModel.endStory()
    }

    func testPauseKeepsPlayedCuesAndResumeDoesNotReplayThem() async throws {
        addCloudWolfAndCave()
        recognizer.text = "page text"
        pages.result = PageAnalysis(
            cues: [LLMSoundMatch(id: "wolf_howl", trigger: "the wolf howled at the moon")], ambience: nil, upcoming: []
        )
        await viewModel.prepareBook([UIImage()])
        llm.close()
        speech.send("the wolf howled at the moon")
        try await waitUntil(timeout: 0.5) { self.player.playedIDs.contains("wolf_howl") }

        viewModel.pauseReading()
        XCTAssertTrue(viewModel.isPaused)
        XCTAssertEqual(viewModel.state, .ready)
        XCTAssertEqual(viewModel.firedCueCount, 1)

        viewModel.resumeReading()
        try await waitUntil { self.viewModel.state == .listening }
        XCTAssertFalse(viewModel.isPaused)
        speech.send("the wolf howled at the moon")
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(player.playedIDs.filter { $0 == "wolf_howl" }.count, 1, "Resuming doesn't replay the page")

        viewModel.endStory()
        XCTAssertEqual(viewModel.state, .ready)
    }

    func testBackgroundSoundStartedByAKeywordShowsAsTheScene() async throws {
        llm.close()
        speech.send("Deep in the forest")
        try await waitUntil { self.viewModel.sceneIDs == ["forest_ambience"] }
        XCTAssertNil(viewModel.lastOneShot, "Background sounds aren't shown as the latest sound")
        speech.send("Deep in the forest a dog")
        try await waitUntil { self.viewModel.lastOneShot?.soundID == "dog_bark" }
        XCTAssertEqual(viewModel.sceneIDs, ["forest_ambience"])
    }

    /// The rain played its half minute. Live analysis names the scene again
    /// for every stretch while the story stays in the rain: that doesn't
    /// start it again. Coming back to the rain later does.
    func testABackgroundSoundPlaysOnceWhileTheSceneStaysTheSame() async throws {
        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: ["rain_light"]) }
        speech.send("It began to rain softly on the little house that night")
        try await waitUntil { self.viewModel.sceneIDs == ["rain_light"] }

        player.onAmbienceEnded?("rain_light")
        XCTAssertEqual(viewModel.sceneIDs, [], "The screen stops showing it")

        now = now.addingTimeInterval(20)
        speech.send("It began to rain softly on the little house that night. Drip drop went the water on the old roof above")
        try await waitUntil { self.llm.calls.count == 2 && self.player.sceneCalls.count == 2 }
        XCTAssertEqual(player.sceneCalls.last, [])
        XCTAssertEqual(viewModel.sceneIDs, [])

        now = now.addingTimeInterval(AmbienceTime.rest + 5)
        var story = "It began to rain softly on the little house that night. Drip drop went the water on the old roof above"
        story += ". Everybody listened to the drops outside for a long while"
        speech.send(story)
        try await waitUntil { self.llm.calls.count == 3 && self.player.sceneCalls.count == 3 }
        XCTAssertEqual(viewModel.sceneIDs, [], "Still the same scene")

        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: []) }
        story += ". Then they all went down to the quiet cellar together"
        speech.send(story)
        try await waitUntil { self.llm.calls.count == 4 && self.player.sceneCalls.count == 4 }
        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: ["rain_light"]) }
        story += ". Afterwards they stepped back out under the dripping sky"
        speech.send(story)
        try await waitUntil { self.viewModel.sceneIDs == ["rain_light"] }
    }

    /// The word itself may start a background sound again, once it has rested.
    func testAKeywordBringsABackgroundSoundBackOnlyAfterARest() async throws {
        llm.close()
        speech.send("Deep in the forest")
        try await waitUntil { self.viewModel.sceneIDs == ["forest_ambience"] }
        player.onAmbienceEnded?("forest_ambience")
        now = now.addingTimeInterval(20)
        speech.send("Deep in the forest there was another forest")
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(viewModel.sceneIDs, [])
        now = now.addingTimeInterval(AmbienceTime.rest)
        speech.send("Deep in the forest there was another forest, and behind it one more forest")
        try await waitUntil { self.viewModel.sceneIDs == ["forest_ambience"] }
    }

    /// Photographed pages play their background for as long as their plan
    /// says. A page that is all about the cave brings it back at once; one
    /// that only mentions it doesn't.
    func testPagesPlayTheirBackgroundForThePlansTime() async throws {
        addCloudWolfAndCave()
        viewModel.beginStory()
        recognizer.texts = ["Into the dark cave they went.", "They sat down.", "Water dripped all around them, all night."]
        pages.results = [
            recognizer.texts[0]: PageAnalysis(cues: [], ambience: ["cave_drips"], ambienceSeconds: 20, upcoming: []),
            recognizer.texts[1]: PageAnalysis(cues: [], ambience: ["cave_drips"], ambienceSeconds: 30, upcoming: []),
            recognizer.texts[2]: PageAnalysis(cues: [], ambience: ["cave_drips"], ambienceSeconds: 90, upcoming: []),
        ]
        await viewModel.prepareBook([UIImage(), UIImage(), UIImage()])
        XCTAssertEqual(viewModel.bookPages.map(\.ambienceSeconds), [20, 30, 90])
        XCTAssertEqual(player.sceneCalls.last, ["cave_drips"])
        XCTAssertEqual(player.sceneSeconds, ["cave_drips": 20])

        player.onAmbienceEnded?("cave_drips")
        viewModel.nextPage()
        XCTAssertEqual(player.sceneCalls.last, [], "It just played")
        viewModel.nextPage()
        XCTAssertEqual(player.sceneCalls.last, ["cave_drips"])
        XCTAssertEqual(player.sceneSeconds, ["cave_drips": 90])
        XCTAssertEqual(viewModel.sceneIDs, ["cave_drips"])
    }

    /// Turning back to a page without a background leaves the later page's behind.
    func testGoingBackLeavesTheLaterPagesBackgroundBehind() async throws {
        addCloudWolfAndCave()
        viewModel.beginStory()
        recognizer.texts = ["They sat down.", "Into the dark cave they went.", "They ate some bread."]
        pages.results = [recognizer.texts[1]: PageAnalysis(cues: [], ambience: ["cave_drips"], ambienceSeconds: 30, upcoming: [])]
        await viewModel.prepareBook([UIImage(), UIImage(), UIImage()])
        viewModel.nextPage()
        XCTAssertEqual(viewModel.sceneIDs, ["cave_drips"])
        viewModel.nextPage()
        XCTAssertEqual(viewModel.sceneIDs, ["cave_drips"], "Turning forward lets it play out")
        viewModel.previousPage()
        viewModel.previousPage()
        XCTAssertEqual(viewModel.sceneIDs, [])
    }

    func testSceneIsPublishedAndClearedOnStop() async throws {
        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: ["rain_light"]) }
        speech.send("It began to rain softly on the little house that night")
        try await waitUntil { self.viewModel.sceneIDs == ["rain_light"] }
        viewModel.pauseReading()
        XCTAssertEqual(viewModel.sceneIDs, [])
    }

    // MARK: - Continuity: each mention plays once

    func testEarlierKeywordDoesNotReplayWhenTheNextWordIsRead() async throws {
        llm.close()
        speech.send("The dog")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }

        now = now.addingTimeInterval(5) // past every cooldown
        speech.send("The dog saw an elephant")
        try await waitUntil { self.player.playedIDs.contains("elephant_trumpet") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(player.playedIDs.filter { $0 == "dog_bark" }.count, 1, "The dog was only mentioned once")
    }

    func testEarlierChineseKeywordDoesNotReplay() async throws {
        viewModel.changeLanguage(.chinese)
        try await waitUntil { self.viewModel.state == .listening }
        llm.close()
        speech.send("小狗")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }

        now = now.addingTimeInterval(5)
        speech.send("小狗跑过来，大象")
        try await waitUntil { self.player.playedIDs.contains("elephant_trumpet") }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertEqual(player.playedIDs.filter { $0 == "dog_bark" }.count, 1)
    }

    func testRepeatedMentionPlaysAgainAfterTheCooldown() async throws {
        llm.close()
        speech.send("The dog")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }
        now = now.addingTimeInterval(5)
        speech.send("The dog ran home and then the dog")
        try await waitUntil { self.player.playedIDs.filter { $0 == "dog_bark" }.count == 2 }
    }

    func testKeywordCorrectedByALaterPartialResultStillPlays() async throws {
        llm.close()
        speech.send("Along came an elegant")
        try await Task.sleep(nanoseconds: 50_000_000)
        speech.send("Along came an elephant") // recognition revises the last word
        try await waitUntil { self.player.playedIDs.contains("elephant_trumpet") }
    }

    func testLLMSoundFromEarlierContextIsNotReplayed() async throws {
        // The model sees earlier text as context and may name its sounds again.
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "dog_bark", trigger: "the dog")]) }
        speech.send("The dog slept by the fire all night long and dreamed of big bones")
        try await waitUntil { self.llm.calls.count == 1 && !self.viewModel.analysisLogs.filter { $0.method == .llm || $0.method == .noMatch }.isEmpty }
        now = now.addingTimeInterval(10)
        speech.send("The dog slept by the fire all night long and dreamed of big bones. In the morning the sun came up over the quiet hills")
        try await waitUntil { self.llm.calls.count == 2 && self.viewModel.analysisLogs.filter { $0.method == .llm || $0.method == .noMatch }.count >= 2 }
        XCTAssertEqual(player.playedIDs.filter { $0 == "dog_bark" }.count, 1, "The second segment never mentions the dog")
    }

    /// The model sometimes names a sound the new text doesn't describe
    /// (a howl for "jumped out from behind a rock"): its phrase isn't in
    /// the text, so it isn't played.
    func testLLMSoundWhosePhraseIsNotInTheTextIsSkipped() async throws {
        addCloudWolfAndCave()
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "wolf_howl", trigger: "howled at the moon")]) }
        speech.send("Then something jumped out from behind a big grey rock")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }
        XCTAssertFalse(player.playedIDs.contains("wolf_howl"))
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.note?.contains("not in the new text") == true })
    }

    /// A wolf the keyword path just howled for isn't growled for again by
    /// the LLM a moment later.
    func testLLMDoesNotAddASecondSoundForTheSameThing() async throws {
        addCloudWolfAndCave()
        catalog.cloud["wolf_growl"] = SoundInfo(isAmbience: false, type: .animal, entity: "wolf", intensity: .normal)
        llm.responder = { _ in .sounds([LLMSoundMatch(id: "wolf_growl", trigger: "grey wolf")]) }
        speech.send("Suddenly a big grey wolf jumped out from behind a rock")
        try await waitUntil { self.viewModel.analysisLogs.contains { $0.method == .llm } }
        XCTAssertEqual(player.playedIDs.filter { $0.hasPrefix("wolf") }, ["wolf_howl"])
    }

    /// Recognition reports "窗外猫" and "窗外猫头" before "窗外猫头鹰": the
    /// cat in them must wait for the next words, while "小猫" on its own
    /// plays once the words stop.
    func testOwlHeardInPiecesIsNotACat() async throws {
        viewModel.changeLanguage(.chinese)
        try await waitUntil { self.viewModel.state == .listening }
        llm.close()
        speech.send("窗外猫")
        try await Task.sleep(nanoseconds: 50_000_000)
        speech.send("窗外猫头")
        try await Task.sleep(nanoseconds: 50_000_000)
        speech.send("窗外猫头鹰")
        try await waitUntil { self.player.playedIDs.contains("owl_hoot") }
        XCTAssertFalse(player.playedIDs.contains("cat_meow"))

        speech.send("窗外猫头鹰在叫，我的小猫")
        try await waitUntil(timeout: 1) { self.player.playedIDs.contains("cat_meow") }
    }

    func testSingleWordTriggersAreNotCached() {
        let cache = SoundCache(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString).json"))
        cache.store(triggers: [LLMSoundMatch(id: "wolf_howl", trigger: "howled"), LLMSoundMatch(id: "dog_bark", trigger: "Max barked")], language: .english)
        XCTAssertEqual(cache.lookup(text: "the wind howled", language: .english), [])
        XCTAssertEqual(cache.lookup(text: "then Max barked loudly", language: .english), ["dog_bark"])
        cache.store(triggers: [LLMSoundMatch(id: "wolf_growl", trigger: "大灰狼"), LLMSoundMatch(id: "dog_bark", trigger: "叫")], language: .chinese)
        XCTAssertEqual(cache.lookup(text: "大灰狼又来了", language: .chinese), ["wolf_growl"])
        XCTAssertEqual(cache.lookup(text: "小猫叫", language: .chinese), [])
    }

    // MARK: - Timeline: a page read at a natural pace

    /// Reads a short story a word at a time (4 words per second, real
    /// clock). Every keyword sound must play within 150 ms of its word, a
    /// sound only the LLM knows within its round trip, and each mention
    /// exactly once, in order.
    func testReadingTimelinePlaysEachSoundOnceAndOnTime() async throws {
        viewModel.currentTime = { Date() }
        addCloudWolfAndCave()
        catalog.names = ["wolf"]
        llm.latency = 0.5
        llm.responder = { text in
            // Like the real model, it sometimes repeats sounds from context.
            var sounds = [LLMSoundMatch(id: "dog_bark", trigger: "dog")]
            if text.contains("wolf") { sounds.append(LLMSoundMatch(id: "wolf_howl", trigger: "wolf")) }
            return .sounds(sounds)
        }

        let words = "Once upon a time a dog lived in a little house. One day an elephant came to visit. Then a wolf howled at the moon. The dog barked again."
            .split(separator: " ").map(String.init)
        var spokenAt: [Int: Date] = [:]
        var transcript = ""
        for (index, word) in words.enumerated() {
            transcript += (transcript.isEmpty ? "" : " ") + word
            spokenAt[index] = Date()
            speech.send(transcript)
            try await Task.sleep(nanoseconds: 250_000_000)
        }
        try await waitUntil(timeout: 5) { self.player.playedIDs.contains("wolf_howl") }
        try await Task.sleep(nanoseconds: 3_000_000_000) // let late answers arrive

        XCTAssertEqual(player.playedIDs.filter { ["dog_bark", "elephant_trumpet", "wolf_howl"].contains($0) },
                       ["dog_bark", "elephant_trumpet", "wolf_howl", "dog_bark"])

        func delay(of soundID: String, occurrence: Int, afterWord index: Int) -> TimeInterval {
            let plays = player.plays.filter { $0.soundID == soundID }
            guard plays.count > occurrence, let spoken = spokenAt[index] else { return .infinity }
            return plays[occurrence].at.timeIntervalSince(spoken)
        }
        XCTAssertLessThan(delay(of: "dog_bark", occurrence: 0, afterWord: 5), 0.15)
        XCTAssertLessThan(delay(of: "elephant_trumpet", occurrence: 0, afterWord: 14), 0.15)
        XCTAssertLessThan(delay(of: "dog_bark", occurrence: 1, afterWord: 26), 0.15)
        XCTAssertLessThan(delay(of: "wolf_howl", occurrence: 0, afterWord: 20), 1.2, "Hot word sent at once, plus the 0.5s round trip")
    }

    // MARK: - Telling the reader what's happening

    func testSoundStillDownloadingIsShownUntilItPlays() async throws {
        player.notOnDevice = ["frog_croak"]
        speech.send("The frog")
        try await waitUntil { self.player.playedIDs.contains("frog_croak") }
        XCTAssertEqual(viewModel.soundStatus["frog_croak"], .downloading)
        XCTAssertEqual(viewModel.notice, .downloading(soundID: "frog_croak"))

        player.finishDownload("frog_croak", .played)
        XCTAssertNil(viewModel.soundStatus["frog_croak"])
        XCTAssertNil(viewModel.notice)
    }

    func testSoundArrivingTooLateSaysItPlaysNextTime() async throws {
        player.notOnDevice = ["frog_croak"]
        speech.send("The frog")
        try await waitUntil { self.player.playedIDs.contains("frog_croak") }
        player.finishDownload("frog_croak", .tooLate)
        XCTAssertEqual(viewModel.soundStatus["frog_croak"], .nextTime)
        XCTAssertEqual(viewModel.notice, .downloadedLate(soundID: "frog_croak"))

        // Next time it is on the device and simply plays.
        now = now.addingTimeInterval(5)
        speech.send("The frog sat. Another frog")
        try await waitUntil { self.player.playedIDs.filter { $0 == "frog_croak" }.count == 2 }
        XCTAssertNil(viewModel.soundStatus["frog_croak"])
    }

    func testFailedDownloadSaysSo() async throws {
        player.notOnDevice = ["frog_croak"]
        speech.send("The frog")
        try await waitUntil { self.player.playedIDs.contains("frog_croak") }
        player.finishDownload("frog_croak", .failed)
        XCTAssertEqual(viewModel.soundStatus["frog_croak"], .failed)
        XCTAssertEqual(viewModel.notice, .downloadFailed(soundID: "frog_croak"))
    }

    func testNoConnectionIsShownUntilTheServerAnswers() async throws {
        llm.error = URLError(.notConnectedToInternet)
        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.notice == .offline }

        // A less important notice doesn't hide it.
        speech.onNote?(SpeechNote(kind: .info, text: "x"))
        player.notOnDevice = ["frog_croak"]
        speech.send("Something made a strange noise up in the attic. A frog")
        try await waitUntil { self.player.playedIDs.contains("frog_croak") }
        XCTAssertEqual(viewModel.notice, .offline)

        llm.error = nil
        speech.send("Something made a strange noise up in the attic. A frog sat on the old wooden chair all night")
        try await waitUntil { self.viewModel.notice != .offline }
    }

    func testAtTheDailyLimitLiveAnalysisStopsForTheDayAndKeywordsStillPlay() async throws {
        llm.error = BackendError.dailyLimit
        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.notice == .dailyLimit }
        let asked = llm.calls.count
        llm.error = nil

        speech.send("Something made a strange noise up in the attic. Then the dog barked and something else happened in the night")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(llm.calls.count, asked, "No more live analysis today")
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.note == "daily limit: no live analysis" })
    }

    func testAtTheSubscriptionsMonthlyLimitLiveAnalysisStopsUntilItsDate() async throws {
        let until = Date().addingTimeInterval(3 * 86_400)
        llm.error = BackendError.planLimit(until: until)
        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.notice == .planLimit(until: until) }
        let asked = llm.calls.count
        llm.error = nil

        speech.send("Something made a strange noise up in the attic. Then the dog barked and something else happened in the night")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(llm.calls.count, asked, "No live analysis until the budget is back")
    }

    func testStuckRecognitionIsShownUntilWordsComeBack() async throws {
        speech.onNote?(SpeechNote(kind: .restarting, text: "hearing a voice but no words"))
        try await waitUntil { self.viewModel.notice == .listeningAgain }
        speech.send("Once upon a time")
        try await waitUntil { self.viewModel.notice == nil }
    }

    func testSoundTheLibraryLacksIsNamed() async throws {
        llm.responder = { text in
            SoundAnalysis(sounds: [], ambience: nil, missing: [text.contains("seal") ? "the seal clapped" : "a trumpet"])
        }
        speech.send("On the rocks the seal clapped its flippers")
        try await waitUntil { self.viewModel.notice == .noSoundYet(phrase: "the seal clapped") }
        viewModel.toggleListening()
        viewModel.toggleListening()
        try await waitUntil { self.viewModel.state == .listening }

        // A phrase that wasn't read isn't quoted.
        speech.send("Everyone went home after a long day")
        try await waitUntil { self.viewModel.notice == .noSoundYet(phrase: "") }
    }

    func testNoSoundYetIsNotSaidWhileSomethingPlays() async throws {
        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: ["rain_light"], missing: ["the sky grew dark"]) }
        speech.send("Then the sky grew dark over the little town")
        try await waitUntil { self.viewModel.sceneIDs == ["rain_light"] }
        XCTAssertNil(viewModel.notice)

        // Nor when a keyword already played in that stretch.
        llm.responder = { _ in SoundAnalysis(sounds: [], ambience: nil, missing: ["sang its song"]) }
        speech.send("Then the sky grew dark over the little town. A frog sang its song by the pond")
        try await waitUntil { self.llm.calls.count == 2 }
        try await Task.sleep(nanoseconds: 100_000_000)
        XCTAssertNil(viewModel.notice)
    }

    func testSpeechActivityIsReportedForDucking() async throws {
        speech.send("Once upon a time")
        try await waitUntil { self.player.speechActivityCount > 0 }
    }

    // MARK: - Helpers

    private func waitUntil(
        timeout: TimeInterval = 3,
        file: StaticString = #filePath, line: UInt = #line,
        _ condition: () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline {
                XCTFail("Timed out waiting for condition", file: file, line: line)
                return
            }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
    }
}

// MARK: - Fakes

private final class FakeSpeech: SpeechRecognizing {
    var transcript = ""
    var state: ListeningState = .ready
    var onTranscriptUpdate: ((String) -> Void)?
    var onStateChange: ((ListeningState) -> Void)?
    var onNote: ((SpeechNote) -> Void)?
    var contextualStrings: [String] = []

    var granted = true
    var startError: Error?
    func requestPermissions() async -> Bool { granted }

    func start(language _: ReadingLanguage) async throws {
        if let startError { throw startError }
        state = .listening
        onStateChange?(.listening)
    }

    func stop() {
        state = .ready
    }

    func send(_ text: String) {
        transcript = text
        onTranscriptUpdate?(text)
    }
}

/// Bundled sounds plus whatever a test adds as "cloud" sounds.
private final class FakeCatalog: SoundCatalogProviding {
    var cloud: [String: SoundInfo] = [:]
    var names: Set<String> = []
    func cloudSoundNames() -> Set<String> { names }
    func allSoundIDs() -> [String] { BundledSoundCatalog.shared.allSoundIDs() + cloud.keys.sorted() }
    func info(for soundID: String) -> SoundInfo? {
        BundledSoundCatalog.shared.info(for: soundID) ?? cloud[soundID]
    }
}

private final class FakePageAnalyzer: PageAnalyzing, @unchecked Sendable {
    var result = PageAnalysis(cues: [], ambience: nil, upcoming: [])
    /// Per page text, instead of `result`.
    var results: [String: PageAnalysis] = [:]
    /// Per page text, when the request carries the book's overview.
    var knowingBook: [String: PageAnalysis] = [:]
    var errorKnowingBook: Error?
    var error: Error?
    var delay: UInt64 = 0
    private(set) var texts: [String] = []
    private(set) var contexts: [String: String] = [:]
    private var inFlight = 0
    private(set) var maxInFlight = 0
    private(set) var requests: [PageAnalysisRequest] = []
    var overviewResult = BookOverview(brief: "", sounds: [])
    var shared: SharedBookPlan?
    var prediction = CoverPrediction(sounds: [], ambience: [])
    private(set) var predictions: [(title: String, picture: Data?)] = []
    var predictionDelay: UInt64 = 0
    func predictFromCover(title: String, picture: Data?, language _: ReadingLanguage) async throws -> CoverPrediction {
        predictions.append((title, picture))
        if predictionDelay > 0 { try await Task.sleep(nanoseconds: predictionDelay) }
        return prediction
    }
    private(set) var sharedLookups: [String] = []
    func sharedPlan(isbn: String, language _: ReadingLanguage) async throws -> SharedBookPlan? {
        sharedLookups.append(isbn)
        return shared
    }
    var overviewError: Error?
    var overviewDelay: UInt64 = 0
    private(set) var overviewPages: [[String]] = []
    /// When the overview was asked for, relative to page requests.
    private(set) var overviewAfterPages: Int?
    func overview(of pages: [String]) async throws -> BookOverview {
        overviewPages.append(pages)
        overviewAfterPages = texts.count
        if overviewDelay > 0 { try await Task.sleep(nanoseconds: overviewDelay) }
        if let overviewError { throw overviewError }
        return overviewResult
    }
    /// Pages are analyzed on several threads at once.
    private let lock = NSLock()

    func analyzePage(_ request: PageAnalysisRequest) async throws -> PageAnalysis {
        let text = request.text
        lock.withLock {
            requests.append(request)
            texts.append(text)
            contexts[text] = request.context
            inFlight += 1
            maxInFlight = max(maxInFlight, inFlight)
        }
        defer { lock.withLock { inFlight -= 1 } }
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        if let error { throw error }
        if !request.overview.isEmpty {
            if let errorKnowingBook { throw errorKnowingBook }
            if let analysis = knowingBook[text] { return analysis }
        }
        return results[text] ?? result
    }
}

private final class FakeTextRecognizer: PageTextRecognizing {
    var text = ""
    /// Read in turn, one per photo, before falling back to `text`.
    var texts: [String] = []
    var error: Error?
    var delay: UInt64 = 0
    func recognizeText(in _: UIImage, language _: ReadingLanguage) async throws -> String {
        if delay > 0 { try await Task.sleep(nanoseconds: delay) }
        if let error { throw error }
        return texts.isEmpty ? text : texts.removeFirst()
    }
}

private final class FakePrefetcher: SoundPrefetching {
    private(set) var requested: [[String]] = []
    /// Sounds already on the phone; nil means all of them.
    var onDevice: Set<String>?
    func isOnDevice(_ soundID: String) -> Bool { onDevice?.contains(soundID) ?? true }
    func prefetch(_ soundIDs: [String]) -> [String] {
        if !soundIDs.isEmpty { requested.append(soundIDs) }
        return soundIDs
    }
}

private final class FakePlayer: SoundEffectPlaying {
    private(set) var playedIDs: [String] = []
    private(set) var plays: [(soundID: String, at: Date)] = []
    private(set) var sceneCalls: [[String]] = []
    private(set) var speechActivityCount = 0
    var onDownload: ((SoundDownload) -> Void)?
    var onAmbienceEnded: ((String) -> Void)?
    /// Sounds that have to be downloaded before they play.
    var notOnDevice: Set<String> = []

    func play(event: StoryEvent) {
        playedIDs.append(event.soundID)
        plays.append((event.soundID, Date()))
        if notOnDevice.contains(event.soundID) {
            onDownload?(SoundDownload(soundID: event.soundID, phase: .started))
        }
    }
    func finishDownload(_ soundID: String, _ phase: SoundDownload.Phase) {
        notOnDevice.remove(soundID)
        onDownload?(SoundDownload(soundID: soundID, phase: phase))
    }
    /// The times the last scene asked for, by sound.
    private(set) var sceneSeconds: [String: TimeInterval] = [:]
    func setAmbience(_ events: [StoryEvent]) {
        sceneCalls.append(events.map(\.soundID).sorted())
        sceneSeconds = Dictionary(events.compactMap { event in event.ambienceSeconds.map { (event.soundID, $0) } }, uniquingKeysWith: { $1 })
    }
    func clear() {
        playedIDs = []
        plays = []
        sceneCalls = []
    }
    func noteSpeechActivity() { speechActivityCount += 1 }
    func stopAll() {}
    func setVolume(_: Float) {}
}

/// LLM stand-in whose responses can be held back until `open()` is called.
private final class FakeLLM: SoundMatching, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCalls: [String] = []
    private var recordedContexts: [String] = []
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var isOpen = true

    var responder: (String) -> SoundAnalysis = { _ in .none }
    var error: Error?
    /// Simulated network round trip, in seconds.
    var latency: TimeInterval = 0

    var calls: [String] { lock.withLock { recordedCalls } }
    var contexts: [String] { lock.withLock { recordedContexts } }

    func close() { lock.withLock { isOpen = false } }

    func open() {
        let pending = lock.withLock {
            isOpen = true
            defer { waiters = [] }
            return waiters
        }
        pending.forEach { $0.resume() }
    }

    func analyze(text: String, context: String) async throws -> SoundAnalysis {
        lock.withLock {
            recordedCalls.append(text)
            recordedContexts.append(context)
        }
        await withCheckedContinuation { continuation in
            let resumeNow = lock.withLock {
                if isOpen { return true }
                waiters.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
        if latency > 0 { try? await Task.sleep(nanoseconds: UInt64(latency * 1_000_000_000)) }
        if let error { throw error }
        return responder(text)
    }
}

private extension SoundAnalysis {
    static let none = SoundAnalysis(sounds: [], ambience: nil)
    static func sounds(_ matches: [LLMSoundMatch]) -> SoundAnalysis {
        SoundAnalysis(sounds: matches, ambience: nil)
    }
}

// MARK: - Free plan (stage H)

extension ReadingSessionViewModelTests {
    func testEveryPageOfABookCarriesItsIDAndWordsOnlyBooksSendNoPictures() async throws {
        recognizer.texts = ["Words on the page.", "More words."]
        await viewModel.prepareBook([Self.photo(), Self.photo()])
        let id = try XCTUnwrap(viewModel.openBookID?.uuidString)
        XCTAssertFalse(pages.requests.isEmpty)
        XCTAssertTrue(pages.requests.allSatisfy { $0.picture != nil && $0.scanID == id }, "The server counts the book once")

        let before = pages.requests.count
        recognizer.texts = ["Words on the page.", "More words."]
        await viewModel.prepareBook([Self.photo(), Self.photo()], wordsOnly: true)
        let wordsOnly = pages.requests.dropFirst(before)
        XCTAssertFalse(wordsOnly.isEmpty)
        XCTAssertTrue(wordsOnly.allSatisfy { $0.picture == nil }, "This month's free scans are used up: words only")
        XCTAssertTrue(viewModel.wordsOnlyBook)
        viewModel.closeBook()
        XCTAssertFalse(viewModel.wordsOnlyBook, "Only for that book")
    }

    func testAtTheFreeLimitLiveAnalysisStopsForThisReadingOnly() async throws {
        viewModel.startReading()
        llm.error = BackendError.freeLimit(perDay: 2)
        speech.send("Something made a strange noise up in the attic")
        try await waitUntil { self.viewModel.notice == .freeLimit(perDay: 2) }
        let asked = llm.calls.count
        llm.error = nil

        speech.send("Something made a strange noise up in the attic. Then the dog barked and something else happened in the night")
        try await waitUntil { self.player.playedIDs.contains("dog_bark") }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(llm.calls.count, asked, "Keywords only for the rest of this reading")
        XCTAssertTrue(viewModel.analysisLogs.contains { $0.note == "free plan: no live analysis" })

        // The next reading asks again (the server decides).
        viewModel.endStory()
        viewModel.resetStory()
        viewModel.startReading()
        try await waitUntil { self.viewModel.state == .listening }
        speech.send("A brand new story about a cat who sailed across the sea")
        try await waitUntil { self.llm.calls.count > asked }
    }
}
