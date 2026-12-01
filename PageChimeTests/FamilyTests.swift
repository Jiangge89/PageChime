import XCTest
@testable import PageChime

/// Families (stage G): the shared shelf, joining and leaving, against a
/// stubbed PageChime API.
@MainActor
final class FamilyTests: XCTestCase {
    private let baseURL = URL(string: "https://api.test")!
    private let personal = "shelf_aaaaaaaaaaaaaaaa"
    private let familyShelf = "shelf_ffffffffffffffff"
    private var directory: URL!
    private var store: BookStore!
    private var defaults: UserDefaults!
    private var defaultsName: String!

    override func setUp() async throws {
        StubServer.reset()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("FamilyTests-\(UUID().uuidString)")
        store = BookStore(directory: directory.appendingPathComponent("Books"))
        defaultsName = "FamilyTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: directory)
        StubServer.reset()
    }

    private func accountStore() -> AccountStore {
        let backend = Backend(
            baseURL: baseURL, apiSession: StubServer.session, downloadSession: StubServer.session, sessions: StaticSessions()
        )
        let account = AccountStore(
            api: BackendAccountAPI(backend: backend), store: store, defaults: defaults,
            ledgerURL: directory.appendingPathComponent("ShelfSync.json"), appleCredentialValid: { _ in true }
        )
        account.syncDelay = 60
        return account
    }

    private func book(_ title: String, id: UUID = UUID()) -> StoredBook {
        var page = BookPage(number: 1, text: "Test words on the first page.", status: .ready)
        page.cues = [BookPage.Cue(soundID: "owl_hoot", trigger: "first page", isAmbience: false, type: .animal)]
        return StoredBook(id: id, title: title, language: .english, createdAt: Date(timeIntervalSince1970: 1_700_000_000), pages: [page])
    }

    private func encoded(_ book: StoredBook) throws -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(book)) as? [String: Any])
    }

    private func requests(_ method: String, _ path: String) -> [StubServer.Recorded] {
        StubServer.requests.filter { $0.method == method && $0.path == path }
    }

    private func familyJSON(role: String = "owner", others: Int = 1) -> [String: Any] {
        var members: [[String: Any]] = [["id": "mbr_me00000000000000", "name": "Alex", "number": 1, "role": role, "joinedAt": "2026-11-29T00:00:00Z", "you": true]]
        for n in 0..<others {
            members.append(["id": "mbr_other\(n)0000000000", "name": NSNull(), "number": n + 2, "role": role == "owner" ? "member" : (n == 0 ? "owner" : "member"),
                            "joinedAt": "2026-11-29T01:00:00Z", "you": false])
        }
        return ["id": familyShelf, "role": role, "members": members, "openInvites": 0, "limit": 6]
    }

    /// Every PUT and DELETE on a shelf succeeds.
    private func acceptWrites(on shelf: String, for ids: [UUID]) {
        for id in ids {
            StubServer.routes["/v1/shelves/\(shelf)/books/\(id.uuidString)"] = { request in
                (200, ["id": id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"])
            }
        }
    }

    private func signIn(_ account: AccountStore, name: String? = "Alex") async throws {
        StubServer.routes["/v1/auth/apple"] = { _ in
            (200, ["token": "T2", "expiresIn": 3600, "created": false,
                   "account": ["id": "acct_1", "createdAt": "2026-11-29T00:00:00.000Z",
                               "shelves": [["id": self.personal, "kind": "personal", "role": "owner"]]]])
        }
        if StubServer.routes["/v1/family"] == nil {
            StubServer.routes["/v1/family"] = { _ in (200, ["family": NSNull()]) }
        }
        for shelf in [personal, familyShelf] where StubServer.routes["/v1/shelves/\(shelf)/books"] == nil {
            StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in (200, ["books": []]) }
        }
        try await account.signIn(identityToken: "id-token", authorizationCode: nil, appleUserID: "apple-user", challenge: "c1", name: name)
    }

    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    // MARK: - Joining

    func testCreatingAFamilyPutsThisPhonesBooksOnItsShelf() async throws {
        let mine = book("Mine")
        store.save(mine)
        acceptWrites(on: personal, for: [mine.id])
        acceptWrites(on: familyShelf, for: [mine.id])
        let account = accountStore()
        try await signIn(account)
        XCTAssertEqual(account.account?.appleName, "Alex")
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(personal)/books/\(mine.id.uuidString)").count, 1)

        StubServer.routes["/v1/family"] = { request in
            request.method == "POST" ? (200, ["family": self.familyJSON(others: 0)]) : (200, ["family": NSNull()])
        }
        try await account.createFamily(showingName: true)

        XCTAssertEqual(requests("POST", "/v1/family").first?.body["name"] as? String, "Alex")
        XCTAssertEqual(account.family?.members.count, 1)
        XCTAssertEqual(account.account?.familyID, familyShelf)
        XCTAssertEqual(account.account?.activeShelfID, familyShelf)
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(familyShelf)/books/\(mine.id.uuidString)").count, 1, "This phone's books go on the family's shelf")
        XCTAssertEqual(account.sync?.ledger.shelf, familyShelf)

        // New books go to the family's shelf, not the personal one.
        let added = book("Added later")
        acceptWrites(on: familyShelf, for: [added.id])
        store.save(added)
        await settle()
        await account.syncNow()
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(familyShelf)/books/\(added.id.uuidString)").count, 1)
        XCTAssertTrue(requests("PUT", "/v1/shelves/\(personal)/books/\(added.id.uuidString)").isEmpty)

        // Remembered across launches.
        let relaunched = accountStore()
        XCTAssertEqual(relaunched.account?.familyID, familyShelf)
        XCTAssertEqual(relaunched.family, account.family)
    }

    func testNameIsSentOnlyWhenShown() async throws {
        let account = accountStore()
        try await signIn(account)
        StubServer.routes["/v1/family/join"] = { _ in (200, ["family": self.familyJSON(role: "member")]) }
        try await account.joinFamily(code: "K7MX-4QPA", showingName: false)
        let join = try XCTUnwrap(requests("POST", "/v1/family/join").first)
        XCTAssertEqual(join.body["code"] as? String, "K7MX-4QPA")
        XCTAssertTrue(join.body["name"] is NSNull)
        XCTAssertEqual(account.family?.isOwner, false)
    }

    func testFamilyJoinedOnAnotherPhoneBringsItsBooksDown() async throws {
        let mine = book("Mine")
        store.save(mine)
        acceptWrites(on: personal, for: [mine.id])
        acceptWrites(on: familyShelf, for: [mine.id])
        let account = accountStore()
        try await signIn(account)
        XCTAssertNil(account.family)

        let mums = book("Photographed by Mum")
        let mumsJSON = try encoded(mums)
        StubServer.routes["/v1/family"] = { _ in (200, ["family": self.familyJSON(role: "member")]) }
        StubServer.routes["/v1/shelves/\(familyShelf)/books"] = { _ in
            (200, ["books": [["id": mums.id.uuidString, "modifiedAt": "2026-11-29T09:00:00.000Z", "deleted": false]]])
        }
        StubServer.routes["/v1/shelves/\(familyShelf)/books/\(mums.id.uuidString)"] = { _ in
            (200, ["id": mums.id.uuidString, "modifiedAt": "2026-11-29T09:00:00.000Z", "deleted": false, "book": mumsJSON])
        }
        await account.appBecameActive()

        XCTAssertEqual(account.account?.activeShelfID, familyShelf)
        XCTAssertEqual(Set(store.all().map(\.title)), ["Mine", "Photographed by Mum"])
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(familyShelf)/books/\(mine.id.uuidString)").count, 1)
    }

    func testServerRefusalsComeBackAsFamilyErrors() async throws {
        let account = accountStore()
        try await signIn(account)
        StubServer.routes["/v1/family/join"] = { _ in (409, ["error": "family full", "code": "family_full"]) }
        do {
            try await account.joinFamily(code: "K7MX-4QPA", showingName: true)
            XCTFail("Should throw")
        } catch let error as FamilyError {
            XCTAssertEqual(error, .familyFull)
        }
        XCTAssertNil(account.account?.familyID, "Still on the personal shelf")
        StubServer.routes["/v1/family/invites"] = { _ in (409, ["error": "too many invites", "code": "too_many_invites"]) }
        do {
            _ = try await account.invite()
            XCTFail("Should throw")
        } catch let error as FamilyError {
            XCTAssertEqual(error, .tooManyInvites)
        }
        XCTAssertFalse(familyFailureText(FamilyError.inviteInvalid, copy: Copy(chinese: true)).isEmpty)
    }

    func testAnInviteComesBackWithItsLink() async throws {
        let account = accountStore()
        try await signIn(account)
        StubServer.routes["/v1/family/invites"] = { _ in
            (200, ["code": "K7MX-4QPA", "link": "https://api.test/join/K7MX-4QPA", "expiresAt": "2026-12-06T08:00:00.000Z"])
        }
        let invite = try await account.invite()
        XCTAssertEqual(invite.code, "K7MX-4QPA")
        XCTAssertEqual(invite.link.absoluteString, "https://api.test/join/K7MX-4QPA")
        XCTAssertNotNil(invite.expiresAt)
    }

    // MARK: - Leaving

    func testLeavingKeepsTheBooksAndMakesTheOwnShelfMatchThePhone() async throws {
        let kept = book("Kept")
        store.save(kept)
        // On the personal shelf from before the family, then deleted while in it.
        let deletedInFamily = UUID()
        acceptWrites(on: personal, for: [kept.id, deletedInFamily])
        acceptWrites(on: familyShelf, for: [kept.id])
        StubServer.routes["/v1/family"] = { _ in (200, ["family": self.familyJSON()]) }
        let account = accountStore()
        try await signIn(account)
        XCTAssertEqual(account.account?.activeShelfID, familyShelf)

        StubServer.routes["/v1/shelves/\(personal)/books"] = { _ in
            (200, ["books": [
                ["id": kept.id.uuidString, "modifiedAt": "2026-11-20T08:00:00.000Z", "deleted": false],
                ["id": deletedInFamily.uuidString, "modifiedAt": "2026-11-20T08:00:00.000Z", "deleted": false],
            ]])
        }
        StubServer.routes["/v1/family/leave"] = { _ in (200, ["outcome": "handedOver", "family": NSNull()]) }
        StubServer.routes["/v1/family"] = { _ in (200, ["family": NSNull()]) }
        let outcome = try await account.leaveFamily()

        XCTAssertEqual(outcome, .handedOver)
        XCTAssertNil(account.family)
        XCTAssertEqual(account.account?.activeShelfID, personal)
        XCTAssertEqual(store.all().map(\.title), ["Kept"])
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(personal)/books/\(kept.id.uuidString)").count, 1,
                       "Signed in already in the family, so uploaded to the own shelf only on leaving")
        XCTAssertEqual(requests("DELETE", "/v1/shelves/\(personal)/books/\(deletedInFamily.uuidString)").count, 1,
                       "A book deleted while in the family doesn't come back from the old shelf")
        XCTAssertTrue(requests("GET", "/v1/shelves/\(personal)/books/\(deletedInFamily.uuidString)").isEmpty)
        XCTAssertNil(account.sync?.ledger.mirror, "Back to the normal rule after one round")
    }

    func testRemovedFromTheFamilyFallsBackToTheOwnShelf() async throws {
        let mine = book("Mine")
        store.save(mine)
        acceptWrites(on: personal, for: [mine.id])
        acceptWrites(on: familyShelf, for: [mine.id])
        StubServer.routes["/v1/family"] = { _ in (200, ["family": self.familyJSON(role: "member")]) }
        let account = accountStore()
        try await signIn(account)
        XCTAssertEqual(account.account?.activeShelfID, familyShelf)
        let personalUploads = requests("PUT", "/v1/shelves/\(personal)/books/\(mine.id.uuidString)").count

        // The owner removed this account: the family's shelf is gone for it.
        StubServer.routes["/v1/shelves/\(familyShelf)/books"] = { _ in (404, ["error": "not found"]) }
        StubServer.routes["/v1/family"] = { _ in (200, ["family": NSNull()]) }
        await account.syncNow()

        XCTAssertNil(account.family)
        XCTAssertEqual(account.account?.activeShelfID, personal)
        XCTAssertEqual(requests("PUT", "/v1/shelves/\(personal)/books/\(mine.id.uuidString)").count, personalUploads + 1)
        XCTAssertEqual(store.all().map(\.title), ["Mine"])
        if case .synced = account.syncState {} else { XCTFail("Synced with the own shelf: \(account.syncState)") }
    }

    func testDeletingTheAccountForgetsTheFamily() async throws {
        StubServer.routes["/v1/family"] = { _ in (200, ["family": self.familyJSON()]) }
        let account = accountStore()
        try await signIn(account)
        XCTAssertNotNil(account.family)
        StubServer.routes["/v1/account"] = { _ in
            (200, ["deleted": true, "appleAccess": "revoked", "family": "handedOver", "token": "T3", "expiresIn": 3600])
        }
        try await account.deleteAccount()
        XCTAssertNil(account.family)
        XCTAssertNil(defaults.data(forKey: AccountStore.familyDefaultsKey))
    }

    // MARK: - Words and links

    func testInviteCodesAndLinks() {
        XCTAssertEqual(FamilyInviteCode.normalize("k7mx 4qpa"), "K7MX-4QPA")
        XCTAssertEqual(FamilyInviteCode.normalize("K7MX-4QPA"), "K7MX-4QPA")
        XCTAssertNil(FamilyInviteCode.normalize("K7MX-4QP0"))
        XCTAssertNil(FamilyInviteCode.normalize("K7MX"))
        XCTAssertEqual(FamilyInviteCode.from(URL(string: "pagechime://join/k7mx-4qpa")!), "K7MX-4QPA")
        XCTAssertEqual(FamilyInviteCode.from(URL(string: "https://pagechime-api.example.dev/join/K7MX4QPA")!), "K7MX-4QPA")
        XCTAssertEqual(FamilyInviteCode.from(URL(string: "https://pagechime.cliffdao.com/join/K7MX-4QPA")!), "K7MX-4QPA")
        XCTAssertNil(FamilyInviteCode.from(URL(string: "pagechime://other/K7MX-4QPA")!))
        XCTAssertNil(FamilyInviteCode.from(URL(string: "https://example.dev/join/")!))

        let account = accountStore()
        XCTAssertTrue(account.open(URL(string: "pagechime://join/K7MX-4QPA")!))
        XCTAssertEqual(account.pendingInvite, PendingInvite(code: "K7MX-4QPA"))
        XCTAssertFalse(account.open(URL(string: "pagechime://nothing")!))
    }

    func testMembersWithoutANameAreNumbered() throws {
        let family = try XCTUnwrap(Family.decode(familyJSON(others: 2)))
        // The UI language follows the phone (stage J), so expect whichever the tests run in.
        let copy = Copy()
        XCTAssertEqual(family.members.map { familyLabel($0, copy: copy) },
                       ["Alex", copy("Family member 2", "家人 2"), copy("Family member 3", "家人 3")])
        XCTAssertEqual(family.heir?.number, 2)
        XCTAssertTrue(familyDeletionNote(family, copy: copy).contains(copy("Family member 2", "家人 2")))

        let alone = try XCTUnwrap(Family.decode(familyJSON(others: 0)))
        XCTAssertNil(alone.heir)
        XCTAssertTrue(familyDeletionNote(alone, copy: copy).contains(copy("deleted too", "一起删除")))

        let member = try XCTUnwrap(Family.decode(familyJSON(role: "member")))
        XCTAssertTrue(familyDeletionNote(member, copy: copy).contains(copy("You leave the family", "你会离开家庭")))
        XCTAssertNil(try Family.decode(NSNull()))
    }

    func testAppleNameIsOptional() {
        var components = PersonNameComponents()
        XCTAssertNil(AccountStore.displayName(nil))
        XCTAssertNil(AccountStore.displayName(components))
        components.givenName = "Alex"
        XCTAssertEqual(AccountStore.displayName(components), "Alex")
    }
}

/// Families come with Plus (design doc 10.2): the server says so with 402.
final class FamilyPlusTests: XCTestCase {
    func testServerCodeForAFamilyWithoutPlus() {
        XCTAssertEqual(FamilyError(rawValue: "subscription_required"), .subscriptionRequired)
        let text = familyFailureText(FamilyError.subscriptionRequired, copy: Copy())
        XCTAssertTrue(text.contains("PageChime Plus"), text)
    }

    func testServerCodeForSwitchingFamiliesTooSoon() {
        XCTAssertEqual(FamilyError(rawValue: "switched_recently"), .switchedRecently)
        let text = familyFailureText(FamilyError.switchedRecently, copy: Copy())
        XCTAssertTrue(text.contains("year"), text)
        XCTAssertTrue(text.contains("go back"), text)
    }

    func testPlanSaysWhenPlusComesThroughTheFamily() throws {
        let json = """
        {"subscribed": true, "through": "family", "subscription": {"productId": "com.cliffdao.pagechime.plus.yearly", "expiresAt": 1893456000000},
         "free": {"bookScans": {"limit": 3, "used": 0, "remaining": 3}, "liveReadings": {"limit": 2, "used": 0, "remaining": 2}}}
        """
        let plan = try JSONDecoder().decode(PlanStatus.self, from: Data(json.utf8))
        XCTAssertTrue(plan.subscribed)
        XCTAssertEqual(plan.through, "family")
    }
}
