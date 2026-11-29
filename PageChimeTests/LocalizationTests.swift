import XCTest
@testable import PageChime

/// The UI text in Localizable.xcstrings, in the app's language.
final class LocalizationTests: XCTestCase {
    private func bundle(_ localization: String) throws -> Bundle {
        let app = Bundle(for: ReadingSessionViewModel.self)
        let path = try XCTUnwrap(app.path(forResource: localization, ofType: "lproj"), "No \(localization) in the app")
        return try XCTUnwrap(Bundle(path: path))
    }

    func testTheAppIsTranslatedIntoSimplifiedAndTraditionalChinese() throws {
        XCTAssertEqual(try bundle("zh-Hans").localizedString(forKey: "Settings", value: nil, table: nil), "设置")
        XCTAssertEqual(try bundle("zh-Hant").localizedString(forKey: "Settings", value: nil, table: nil), "設定")
        XCTAssertEqual(try bundle("zh-Hant").localizedString(forKey: "Read without photographing", value: nil, table: nil), "不拍書，直接讀")
    }

    func testFormatsKeepTheirArguments() throws {
        let format = try bundle("zh-Hant").localizedString(forKey: "Page %lld", value: nil, table: nil)
        XCTAssertEqual(String(format: format, 3), "第 3 頁")
    }

    /// Chinese has no plural, so it leaves out the English "pages"/"sounds"
    /// arguments and numbers the ones it keeps.
    func testChineseCanLeaveOutTheEnglishPluralWords() throws {
        let format = try bundle("zh-Hans").localizedString(forKey: "%lld %@ ready · %lld %@", value: nil, table: nil)
        XCTAssertEqual(format, "%1$lld 页已就绪 · 共 %3$lld 个音效")
        XCTAssertEqual(String(format: format, 12, "pages", 30, "sounds"), "12 页已就绪 · 共 30 个音效")
        let reversed = try bundle("zh-Hant").localizedString(forKey: "%lld of %lld sounds on this page", value: nil, table: nil)
        XCTAssertEqual(String(format: reversed, 2, 5), "這一頁 5 個音效，已響 2 個")
    }

    func testCopyNotYetInTheCatalogFollowsTheAppLanguage() {
        XCTAssertEqual(Copy.language(for: "en"), .english)
        XCTAssertEqual(Copy.language(for: "de"), .english)
        XCTAssertEqual(Copy.language(for: "zh-Hans"), .simplifiedChinese)
        XCTAssertEqual(Copy.language(for: "zh-Hant"), .traditionalChinese)
        XCTAssertEqual(Copy.language(for: "zh_TW"), .traditionalChinese)
        XCTAssertEqual(Copy.language(for: "zh-HK"), .traditionalChinese)
    }
}
