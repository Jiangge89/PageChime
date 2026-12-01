import XCTest
@testable import PageChime

/// What the app says leaves the phone has to match what it sends.
final class PrivacyTextTests: XCTestCase {
    func testSettingsSaysWordsHeardOnUnphotographedPagesAreAnalyzedLive() {
        for improving in [false, true] {
            let footer = SettingsView.privacyFooter(improving: improving)
            XCTAssertTrue(footer.contains("sent for analysis as you read and aren't kept"), footer)
            XCTAssertFalse(footer.contains("kept on this phone only"), footer)
            XCTAssertTrue(footer.contains("Your voice is never recorded"), footer)
        }
        XCTAssertTrue(SettingsView.privacyFooter(improving: false).contains("Reading records aren't uploaded"))
        XCTAssertTrue(SettingsView.privacyFooter(improving: true).contains("uploaded when they need it"))
    }
}
