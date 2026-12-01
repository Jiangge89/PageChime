import CryptoKit
import XCTest
@testable import PageChime

/// Sign in with Apple, the cloud shelf and deleting the account, against a
/// stubbed PageChime API.
@MainActor
final class AccountTests: XCTestCase {
    private let baseURL = URL(string: "https://api.test")!
    private let shelf = "shelf_aaaaaaaaaaaaaaaa"
    private var directory: URL!
    private var store: BookStore!
    private var defaults: UserDefaults!
    private var defaultsName: String!

    override func setUp() async throws {
        StubServer.reset()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("AccountTests-\(UUID().uuidString)")
        store = BookStore(directory: directory.appendingPathComponent("Books"))
        defaultsName = "AccountTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsName)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: defaultsName)
        try? FileManager.default.removeItem(at: directory)
        StubServer.reset()
    }

    private func accountStore(appleCredentialValid: @escaping (String) async -> Bool? = { _ in true }) -> AccountStore {
        let backend = Backend(
            baseURL: baseURL, apiSession: StubServer.session, downloadSession: StubServer.session, sessions: StaticSessions()
        )
        let account = AccountStore(
            api: BackendAccountAPI(backend: backend), store: store, defaults: defaults,
            ledgerURL: directory.appendingPathComponent("ShelfSync.json"), appleCredentialValid: appleCredentialValid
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

    private func stubSignIn() {
        StubServer.routes["/v1/auth/apple"] = { _ in
            (200, ["token": "T2", "expiresIn": 3600, "created": true,
                   "account": ["id": "acct_1", "createdAt": "2026-11-29T00:00:00.000Z",
                               "shelves": [["id": self.shelf, "kind": "personal", "role": "owner"]]]])
        }
    }

    private func requests(_ method: String, _ path: String) -> [StubServer.Recorded] {
        StubServer.requests.filter { $0.method == method && $0.path == path }
    }

    private func signedIn(_ account: AccountStore) async throws {
        stubSignIn()
        if StubServer.routes["/v1/shelves/\(shelf)/books"] == nil {
            StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in (200, ["books": []]) }
        }
        try await account.signIn(identityToken: "id-token", authorizationCode: "code", appleUserID: "apple-user", challenge: "c1")
    }

    /// Waits for `BookStore.onChange` to reach the account (it hops to the main actor).
    private func settle() async {
        for _ in 0..<5 { await Task.yield() }
    }

    func testNonceIsTheHashOfTheChallenge() {
        XCTAssertEqual(AccountStore.nonce(for: "abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }

    func testSigningInUploadsEveryBookOnThePhone() async throws {
        let local = book("On this phone")
        store.save(local)
        store.saveCover(Data([0xFF, 0xD8, 0xFF]), for: local.id)
        let account = accountStore()
        XCTAssertFalse(account.isSignedIn)

        let bookPath = "/v1/shelves/\(shelf)/books/\(local.id.uuidString)"
        StubServer.routes[bookPath] = { request in
            (200, ["id": local.id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"])
        }
        StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in
            (200, ["books": [["id": local.id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "deleted": false]]])
        }
        try await signedIn(account)

        XCTAssertEqual(account.account, SignedInAccount(id: "acct_1", shelfID: shelf, appleUserID: "apple-user"))
        let signIn = try XCTUnwrap(requests("POST", "/v1/auth/apple").first)
        XCTAssertEqual(signIn.body["identityToken"] as? String, "id-token")
        XCTAssertEqual(signIn.body["challenge"] as? String, "c1")
        XCTAssertEqual(signIn.body["authorizationCode"] as? String, "code")

        let upload = try XCTUnwrap(requests("PUT", bookPath).first)
        XCTAssertEqual((upload.body["book"] as? [String: Any])?["title"] as? String, "On this phone")
        XCTAssertEqual(upload.body["cover"] as? String, Data([0xFF, 0xD8, 0xFF]).base64EncodedString())
        XCTAssertNotNil(upload.body["modifiedAt"] as? String)
        XCTAssertTrue(requests("GET", bookPath).isEmpty, "The server has what was just uploaded; nothing to download")
        XCTAssertEqual(account.syncState.isSynced, true)
        XCTAssertFalse(account.sync?.hasPendingChanges ?? true)

        // Remembered across launches.
        XCTAssertEqual(accountStore().account?.id, "acct_1")
    }

    func testBooksFromAnotherDeviceComeDownAndDeletionsReachEveryDevice() async throws {
        let kept = book("Kept")
        let deletedElsewhere = book("Deleted on the iPad")
        store.save(kept)
        store.save(deletedElsewhere)
        let account = accountStore()
        for id in [kept.id, deletedElsewhere.id] {
            StubServer.routes["/v1/shelves/\(shelf)/books/\(id.uuidString)"] = { _ in
                (200, ["id": id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"])
            }
        }
        try await signedIn(account)

        let remote = book("From the iPad")
        let remoteJSON = try encoded(remote)
        StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in
            (200, ["books": [
                ["id": kept.id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "deleted": false],
                ["id": deletedElsewhere.id.uuidString, "modifiedAt": "2026-11-29T09:00:00.000Z", "deleted": true],
                ["id": remote.id.uuidString, "modifiedAt": "2026-11-29T09:30:00.000Z", "deleted": false],
            ]])
        }
        StubServer.routes["/v1/shelves/\(shelf)/books/\(remote.id.uuidString)"] = { _ in
            (200, ["id": remote.id.uuidString, "modifiedAt": "2026-11-29T09:30:00.000Z", "deleted": false,
                   "book": remoteJSON, "cover": Data([1, 2, 3]).base64EncodedString()])
        }
        let restored = expectation(forNotification: .shelfRestored, object: nil)
        await account.syncNow()
        await fulfillment(of: [restored], timeout: 2)

        XCTAssertEqual(Set(store.all().map(\.title)), ["Kept", "From the iPad"])
        XCTAssertEqual(store.book(remote.id), remote, "Pages and cues come back as they were saved")
        XCTAssertEqual(store.coverData(for: remote.id), Data([1, 2, 3]))

        // Syncing again downloads nothing new.
        let downloads = requests("GET", "/v1/shelves/\(shelf)/books/\(remote.id.uuidString)").count
        await account.syncNow()
        XCTAssertEqual(requests("GET", "/v1/shelves/\(shelf)/books/\(remote.id.uuidString)").count, downloads)

        // Deleted here: deleted on the server, so the other devices drop it too.
        StubServer.routes["/v1/shelves/\(shelf)/books/\(kept.id.uuidString)"] = { _ in
            (200, ["id": kept.id.uuidString, "modifiedAt": "2026-11-29T10:00:00.000Z", "result": "saved"])
        }
        store.delete(kept.id)
        await settle()
        XCTAssertTrue(account.sync?.hasPendingChanges ?? false)
        await account.syncNow()
        XCTAssertEqual(requests("DELETE", "/v1/shelves/\(shelf)/books/\(kept.id.uuidString)").count, 1)
        XCTAssertFalse(account.sync?.hasPendingChanges ?? true)
    }

    func testARenameUploadsTheBookAgain() async throws {
        let local = book("Old name")
        store.save(local)
        let account = accountStore()
        let path = "/v1/shelves/\(shelf)/books/\(local.id.uuidString)"
        StubServer.routes[path] = { _ in (200, ["id": local.id.uuidString, "modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"]) }
        try await signedIn(account)

        var renamed = local
        renamed.title = "New name"
        store.save(renamed)
        await settle()
        await account.syncNow()
        XCTAssertEqual((requests("PUT", path).last?.body["book"] as? [String: Any])?["title"] as? String, "New name")
    }

    /// Reading a book on this phone doesn't upload it: an upload just for
    /// that used to overwrite a family member's newer edit.
    func testReadingABookIsNotAChangeForTheCloudShelf() async throws {
        let local = book("Read tonight")
        store.save(local)
        var changes = 0
        store.onChange = { _ in changes += 1 }
        store.markRead(local.id, at: Date(timeIntervalSince1970: 1_800_000_000))
        XCTAssertEqual(changes, 0)
        XCTAssertEqual(store.book(local.id)?.lastReadAt, Date(timeIntervalSince1970: 1_800_000_000))

        // A copy from the server keeps when it was last read here.
        var remote = local
        remote.title = "Renamed on the iPad"
        remote.titleIsCustom = true
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        XCTAssertTrue(store.restore(json: try encoder.encode(remote), cover: nil))
        XCTAssertEqual(store.book(local.id)?.title, "Renamed on the iPad")
        XCTAssertEqual(store.book(local.id)?.lastReadAt, Date(timeIntervalSince1970: 1_800_000_000))
    }

    /// Mum marked a sound wrong on her phone while Dad's phone, behind,
    /// had its own change: both survive, with the newer improved plan.
    func testABookChangedOnTwoPhonesIsMergedNotOverwritten() async throws {
        var local = book("Owl Babies")
        store.save(local)
        let account = accountStore()
        let path = "/v1/shelves/\(shelf)/books/\(local.id.uuidString)"
        var remote = local
        remote.planVersion = 2
        remote.feedback = [SoundFeedback(page: 1, soundID: "owl_hoot", replacement: nil, trigger: "first page", at: Date(timeIntervalSince1970: 1_800_000_100))]
        let remoteJSON = try encoded(remote)
        var serverTime = "2026-11-29T08:00:00.000Z"
        StubServer.routes[path] = { request in
            if request.method == "GET" {
                return (200, ["id": local.id.uuidString, "modifiedAt": serverTime, "deleted": false, "book": remoteJSON])
            }
            return (200, ["id": local.id.uuidString, "modifiedAt": "2026-11-29T10:00:00.000Z", "result": "saved"])
        }
        try await signedIn(account)

        // Since this phone's last sync, another phone changed the book.
        serverTime = "2026-11-29T09:00:00.000Z"
        StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in
            (200, ["books": [["id": local.id.uuidString, "modifiedAt": serverTime, "deleted": false]]])
        }
        local.feedback = [SoundFeedback(page: 1, soundID: "wind_howl", replacement: "storm", trigger: nil, at: Date(timeIntervalSince1970: 1_800_000_200))]
        store.save(local)
        await settle()
        await account.syncNow()

        let sent = try XCTUnwrap(requests("PUT", path).last?.body["book"] as? [String: Any])
        XCTAssertEqual(sent["planVersion"] as? Int, 2, "The improved plan from the other phone")
        let marks = (sent["feedback"] as? [[String: Any]])?.compactMap { $0["soundID"] as? String }
        XCTAssertEqual(Set(marks ?? []), ["owl_hoot", "wind_howl"], "Both phones' marks")
        XCTAssertEqual(store.book(local.id)?.planVersion, 2)
    }

    func testNotSignedInNothingLeavesThePhone() async throws {
        let account = accountStore()
        store.save(book("Private"))
        await settle()
        await account.syncNow()
        XCTAssertFalse(account.isSignedIn)
        XCTAssertTrue(StubServer.requests.isEmpty)
    }

    func testSignedOutOnTheServerSignsThisPhoneOutAndKeepsItsBooks() async throws {
        store.save(book("Mine"))
        let account = accountStore()
        StubServer.routes["/v1/shelves/\(shelf)/books/\(store.all()[0].id.uuidString)"] = { _ in
            (200, ["modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"])
        }
        try await signedIn(account)
        StubServer.routes["/v1/shelves/\(shelf)/books"] = { _ in (403, ["error": "not signed in", "code": "signed_out"]) }
        await account.syncNow()
        XCTAssertFalse(account.isSignedIn)
        XCTAssertNil(defaults.data(forKey: AccountStore.accountDefaultsKey))
        XCTAssertEqual(store.all().map(\.title), ["Mine"])
    }

    func testDeletingTheAccountSignsOutAndKeepsTheBooksOnThePhone() async throws {
        store.save(book("Mine"))
        let account = accountStore()
        StubServer.routes["/v1/shelves/\(shelf)/books/\(store.all()[0].id.uuidString)"] = { _ in
            (200, ["modifiedAt": "2026-11-29T08:00:00.000Z", "result": "saved"])
        }
        try await signedIn(account)

        StubServer.routes["/v1/account"] = { request in
            XCTAssertEqual(request.method, "DELETE")
            return (200, ["deleted": true, "appleAccess": "revoked", "token": "T3", "expiresIn": 3600])
        }
        try await account.deleteAccount()
        XCTAssertEqual(requests("DELETE", "/v1/account").count, 1)
        XCTAssertFalse(account.isSignedIn)
        XCTAssertEqual(store.all().map(\.title), ["Mine"])
        XCTAssertEqual(account.sync?.ledger, ShelfSync.Ledger())

        // Books saved afterwards aren't uploaded.
        let uploads = StubServer.requests.count
        store.save(book("After"))
        await settle()
        await account.syncNow()
        XCTAssertEqual(StubServer.requests.count, uploads)
    }

    func testDeletingFailsVisiblyWhenTheServerCantBeReached() async throws {
        let account = accountStore()
        try await signedIn(account)
        StubServer.routes["/v1/account"] = { _ in (500, ["error": "internal error"]) }
        do {
            try await account.deleteAccount()
            XCTFail("Should throw so the parent can try again")
        } catch {}
        XCTAssertTrue(account.isSignedIn, "Still signed in: nothing was deleted")
    }

    func testAnAppleIDThatStoppedAllowingTheAppSignsOut() async throws {
        var valid = true
        let account = accountStore(appleCredentialValid: { _ in valid })
        try await signedIn(account)
        StubServer.routes["/v1/auth/signout"] = { _ in (200, ["token": "T4", "expiresIn": 3600]) }
        await account.appBecameActive()
        XCTAssertTrue(account.isSignedIn)
        valid = false
        await account.appBecameActive()
        XCTAssertFalse(account.isSignedIn)
        XCTAssertEqual(requests("POST", "/v1/auth/signout").count, 1)
    }

    func testDevelopmentSessionsNameTheSameDeviceEachTime() async throws {
        var devices: [String] = []
        StubServer.routes["/v1/dev-session"] = { request in
            devices.append(request.body["device"] as? String ?? "")
            return (200, ["token": "D\(devices.count)", "expiresIn": 3600])
        }
        let provider = AppAttestSessionProvider(
            http: BackendHTTP(baseURL: baseURL, session: StubServer.session),
            attest: NoAttest(), defaults: defaults, allowDevSessions: true
        )
        let first = try await provider.token()
        await provider.invalidate(first)
        _ = try await provider.token()
        XCTAssertEqual(devices.count, 2)
        XCTAssertEqual(devices[0], devices[1])
        XCTAssertGreaterThanOrEqual(devices[0].count, 8)
    }
}

private extension AccountStore.SyncState {
    var isSynced: Bool {
        if case .synced = self { return true }
        return false
    }
}

private final class NoAttest: AppAttesting {
    var isSupported: Bool { false }
    func generateKey() async throws -> String { throw BackendError.attestationUnsupported }
    func attestKey(_: String, clientDataHash _: Data) async throws -> Data { throw BackendError.attestationUnsupported }
    func generateAssertion(_: String, clientDataHash _: Data) async throws -> Data { throw BackendError.attestationUnsupported }
}
