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

/// The system shows these when it asks for the camera, microphone and
/// speech recognition. A missing translation shows the key's name.
final class PermissionPromptTests: XCTestCase {
    private let keys = ["NSCameraUsageDescription", "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription"]

    func testEveryLanguageHasRealPromptText() throws {
        let bundle = Bundle(for: SpeechRecognizerService.self)
        for localization in bundle.localizations where localization != "Base" {
            let path = try XCTUnwrap(bundle.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: localization), localization)
            let strings = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String], localization)
            for key in keys {
                let text = try XCTUnwrap(strings[key], "\(localization) \(key)")
                XCTAssertNotEqual(text, key, "\(localization) shows the key's name")
                XCTAssertTrue(text.contains("PageChime"), "\(localization) \(key): \(text)")
            }
        }
    }

    func testEnglishPromptsMatchInfoPlist() throws {
        let bundle = Bundle(for: SpeechRecognizerService.self)
        let path = try XCTUnwrap(bundle.path(forResource: "InfoPlist", ofType: "strings", inDirectory: nil, forLocalization: "en"))
        let strings = try XCTUnwrap(NSDictionary(contentsOfFile: path) as? [String: String])
        for key in keys {
            XCTAssertEqual(strings[key], bundle.infoDictionary?[key] as? String, "project.yml and InfoPlist.xcstrings differ for \(key)")
        }
    }

    func testSpeechPermissionMentionsLiveAnalysis() throws {
        let text = try XCTUnwrap(Bundle.main.object(forInfoDictionaryKey: "NSSpeechRecognitionUsageDescription") as? String)
        XCTAssertTrue(text.contains("sent for analysis as you read"), text)
    }
}
