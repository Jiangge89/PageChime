import XCTest
@testable import PageChime

/// The phrases heard while reading that the cache remembers are words heard
/// while reading: kept like reading records (Settings and the privacy policy).
final class SoundCacheTests: XCTestCase {
    private var url: URL!
    private var now = Date(timeIntervalSince1970: 1_800_000_000)

    override func setUp() {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("cache-\(UUID().uuidString)/sound_cache.json")
    }

    private func cache() -> SoundCache { SoundCache(fileURL: url, now: { [unowned self] in self.now }) }
    private let wolf = [LLMSoundMatch(id: "wolf_howl", trigger: "the wolf howled")]

    func testPhrasesHeardMoreThan30DaysAgoAreForgotten() {
        let sounds = cache()
        sounds.store(triggers: wolf, language: .english)
        now += 29 * 86_400
        XCTAssertEqual(sounds.lookup(text: "and the wolf howled at the moon", language: .english), ["wolf_howl"])
        // Used since, but heard 31 days ago: gone.
        now += 2 * 86_400
        XCTAssertEqual(sounds.lookup(text: "and the wolf howled at the moon", language: .english), [])
        XCTAssertEqual(sounds.count, 0)
    }

    func testExpiredPhrasesDontComeBackFromTheFile() {
        let first = cache()
        first.store(triggers: wolf, language: .english)
        first.flush()
        let written = expectation(description: "written")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { written.fulfill() }
        wait(for: [written], timeout: 1)
        XCTAssertEqual(cache().count, 1)
        now += 31 * 86_400
        XCTAssertEqual(cache().count, 0)
    }

    func testKeptOutOfDocumentsAndBackups() throws {
        XCTAssertTrue(SoundCache.defaultURL.path.contains("Application Support"), SoundCache.defaultURL.path)
        let sounds = cache()
        sounds.store(triggers: wolf, language: .english)
        sounds.flush()
        let written = expectation(description: "written")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { written.fulfill() }
        wait(for: [written], timeout: 1)
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }
}
