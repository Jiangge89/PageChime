import XCTest
@testable import PageChime

final class SpeechRecognizerServiceTests: XCTestCase {
    /// The health check (restarts after a stall, a stopped microphone or
    /// the server's one-minute limit) is started from `start(language:)`,
    /// which runs on a background thread. Its timer must still fire.
    func testHealthCheckTimerFiresWhenStartedOffTheMainThread() async {
        let fired = expectation(description: "health check ran")
        fired.assertForOverFulfill = false
        let timer = await Task.detached { () -> DispatchSourceTimer in
            XCTAssertFalse(Thread.isMainThread)
            return SpeechRecognizerService.repeatingOnMain(every: 0.1) {
                XCTAssertTrue(Thread.isMainThread)
                fired.fulfill()
            }
        }.value
        await fulfillment(of: [fired], timeout: 2)
        timer.cancel()
    }

    func testCancelledHealthCheckStopsFiring() async throws {
        var ticks = 0
        let timer = SpeechRecognizerService.repeatingOnMain(every: 0.05) { ticks += 1 }
        timer.cancel()
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertEqual(ticks, 0)
    }
}
