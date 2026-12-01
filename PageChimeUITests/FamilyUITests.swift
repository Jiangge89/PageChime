import XCTest

/// Families in Settings (stage G). The account and family server is faked
/// (`UITEST_ACCOUNT`); two real phones are in docs/acceptance-stage-g.md.
final class FamilyUITests: XCTestCase {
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

    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> XCUIElement {
        for _ in 0..<5 where !(element.exists && element.isHittable) {
            app.swipeUp()
        }
        return element
    }

    /// A text by its label; long ones can't be looked up by identifier.
    private func text(_ label: String, in app: XCUIApplication) -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func openFamily(_ app: XCUIApplication) {
        let row = reveal(app.buttons["openFamily"], in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.tap()
    }

    func testCreatingAFamilyInvitingAndLeaving() {
        let app = launchSettings(account: "signed-in")
        openFamily(app)
        XCTAssertTrue(app.staticTexts["One bookshelf for the whole family"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.switches["familyShowName"].exists, "Offers to show the name Apple gave")
        app.buttons["createFamily"].tap()

        let me = app.descendants(matching: .any)["familyMember-1"]
        XCTAssertTrue(me.waitForExistence(timeout: 5))
        XCTAssertTrue(me.label.contains("Alex"), me.label)
        XCTAssertTrue(me.label.contains("You"), me.label)
        XCTAssertTrue(app.staticTexts["Up to 6 people. Books sync with everyone's phones."].exists)

        app.buttons["inviteFamily"].tap()
        XCTAssertTrue(app.staticTexts["inviteCode"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.staticTexts["inviteCode"].label, "K7MX-4QPA")
        XCTAssertTrue(app.buttons["shareInvite"].exists)
        app.buttons["inviteDone"].tap()
        XCTAssertTrue(app.staticTexts["1 invites not used yet"].waitForExistence(timeout: 5))

        let leave = reveal(app.buttons["leaveFamily"], in: app)
        leave.tap()
        XCTAssertTrue(text("You're the only one in it: the family and its shelf on the server are deleted. The books on this phone stay here and sync with your own shelf again.", in: app).waitForExistence(timeout: 5))
        app.buttons["confirmLeaveFamily"].firstMatch.tap()
        XCTAssertTrue(app.buttons["createFamily"].waitForExistence(timeout: 5))
    }

    func testTheOwnerRemovesAMemberAndDeletingSaysWhoTakesOver() {
        let app = launchSettings(account: "signed-in-family")
        let summary = reveal(app.staticTexts["familySummary"], in: app)
        XCTAssertTrue(summary.waitForExistence(timeout: 5))
        XCTAssertEqual(summary.label, "2 people")

        // Deleting the account would hand the family to the other member.
        reveal(app.buttons["deleteAccount"], in: app).tap()
        let note = app.descendants(matching: .any)["deleteAccountFamily"]
        if !note.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(text("The family you created passes to Family member 2, who joined first after you. The books you put on the family's shelf stay there for your family.", in: app).exists)
        app.buttons["Cancel"].tap()

        openFamily(app)
        let other = app.descendants(matching: .any)["familyMember-2"]
        XCTAssertTrue(other.waitForExistence(timeout: 5))
        XCTAssertTrue(other.label.contains("Family member 2"), other.label)
        app.buttons["removeMember-2"].tap()
        XCTAssertTrue(text("They stop seeing the family's shelf. The books already on their phone stay there. They can't join a different family for 12 months.", in: app).waitForExistence(timeout: 5))
        app.buttons["confirmRemoveMember"].firstMatch.tap()
        XCTAssertTrue(other.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["familyMember-1"].exists)
    }

    func testJoiningWithACode() {
        let app = launchSettings(account: "signed-in")
        openFamily(app)
        XCTAssertTrue(app.buttons["enterInviteCode"].waitForExistence(timeout: 5))
        app.buttons["enterInviteCode"].tap()
        let field = app.textFields["inviteCodeField"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["joinFamily"].isEnabled, "Needs a whole code")
        field.tap()
        field.typeText("k7mx4qpa")
        XCTAssertTrue(app.staticTexts["invitePreview"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["joinFamily"].isEnabled)
        app.buttons["joinFamily"].tap()

        XCTAssertTrue(app.descendants(matching: .any)["familyMember-2"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["familyMember-2"].label.contains("Alex"))
        XCTAssertTrue(app.descendants(matching: .any)["familyMember-1"].label.contains("Created the family"))
        XCTAssertFalse(app.buttons["removeMember-1"].exists, "Only the owner removes members")
    }

    func testAnInviteLinkAsksToSignInFirst() {
        let app = launchSettings(account: "signed-out")
        openFamily(app)
        XCTAssertTrue(app.buttons["familySignIn"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["createFamily"].exists)

        app.open(URL(string: "pagechime://join/K7MX-4QPA")!)
        XCTAssertTrue(app.staticTexts["joinFamilyTitle"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.textFields["inviteCodeField"].value as? String, "K7MX-4QPA")
        XCTAssertTrue(app.buttons["joinSignIn"].exists)
        XCTAssertFalse(app.buttons["joinFamily"].exists)
    }

    /// Nobody in the family subscribes: creating one opens the subscription page.
    func testCreatingAFamilyNeedsPlus() {
        let app = launchSettings(account: "signed-in-free")
        openFamily(app)
        XCTAssertTrue(app.staticTexts["One bookshelf for the whole family"].waitForExistence(timeout: 5))
        app.buttons["createFamily"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["paywall"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["paywallReason"].exists)
    }
}
