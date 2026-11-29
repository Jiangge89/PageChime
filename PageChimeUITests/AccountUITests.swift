import XCTest

/// The optional account in Settings. The account server is faked
/// (`UITEST_ACCOUNT`); Sign in with Apple itself needs a real device.
final class AccountUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launchSettings(account: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-ui-testing", "-ui-reset-state", "-hasCompletedOnboarding", "YES"]
        app.launchEnvironment["UITEST_ACCOUNT"] = account
        app.launch()
        app.buttons["Settings"].tap()
        XCTAssertTrue(app.switches["analyzePicturesToggle"].waitForExistence(timeout: 5))
        return app
    }

    /// The account section is below the reading settings.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        for _ in 0..<4 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        return element
    }

    func testSigningInIsOptionalAndSaysWhatItKeeps() {
        let app = launchSettings(account: "signed-out")
        let open = reveal(app.buttons["openSignIn"], in: app)
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Optional. Sign in to keep your bookshelf when you change phones. Everything works without it."].exists)
        open.tap()

        XCTAssertTrue(app.staticTexts["signInTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["We don't ask for your email. Sharing your name is up to you; only your family sees it."].exists)
        XCTAssertTrue(app.buttons["signInWithApple"].waitForExistence(timeout: 5))
        let withoutAccount = app.staticTexts["You don't have to sign in: PageChime works fully without an account, with your books kept on this phone only."]
        if !withoutAccount.exists { app.swipeUp() }
        XCTAssertTrue(withoutAccount.exists)
    }

    func testDeletingTheAccountSaysWhatGoesAndWhatStaysThenSignsOut() {
        let app = launchSettings(account: "signed-in")
        _ = reveal(app.buttons["deleteAccount"], in: app)
        XCTAssertTrue(app.descendants(matching: .any)["accountSignedIn"].waitForExistence(timeout: 5))

        // Cancelling leaves the account alone.
        app.buttons["deleteAccount"].tap()
        XCTAssertTrue(app.staticTexts["deleteAccountTitle"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Deleted from the server"].exists)
        XCTAssertTrue(app.staticTexts["The books on this phone stay here, as if you'd never signed in."].exists)
        app.buttons["Cancel"].tap()
        XCTAssertTrue(app.buttons["deleteAccount"].waitForExistence(timeout: 5))

        app.buttons["deleteAccount"].tap()
        let confirm = app.buttons["confirmDeleteAccount"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        if !confirm.isHittable { app.swipeUp() }
        confirm.tap()
        XCTAssertTrue(reveal(app.buttons["openSignIn"], in: app).waitForExistence(timeout: 5), "Signed out once the account is deleted")
        XCTAssertFalse(app.buttons["deleteAccount"].exists)
    }

    func testSigningOutKeepsTheBooksAndOffersSigningInAgain() {
        let app = launchSettings(account: "signed-in")
        let signOut = reveal(app.buttons["signOut"], in: app)
        XCTAssertTrue(signOut.waitForExistence(timeout: 5))
        signOut.tap()
        XCTAssertTrue(app.staticTexts["The books on this phone stay here and stop syncing. Your books on the server stay too; sign in again to get them back."].waitForExistence(timeout: 5))
        app.buttons["confirmSignOut"].firstMatch.tap()
        XCTAssertTrue(reveal(app.buttons["openSignIn"], in: app).waitForExistence(timeout: 5))
    }
}
