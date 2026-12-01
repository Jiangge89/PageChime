import AuthenticationServices
import CryptoKit
import Foundation

/// Signed in with Apple: the account and its shelf on the PageChime server.
struct SignedInAccount: Codable, Equatable {
    let id: String
    /// The account's own shelf of books.
    let shelfID: String
    /// Apple's user ID, to check the Apple ID still allows the app.
    let appleUserID: String
    /// The family's shelf, while the account is in one (stage G).
    var familyID: String? = nil
    /// The name Apple gave at sign-in, if the parent shared it. Kept on this
    /// phone; it goes to the server only to show it to the family.
    var appleName: String? = nil

    /// The shelf this phone syncs: the family's while in one, else the account's own.
    var activeShelfID: String { familyID ?? shelfID }
}

enum AccountError: Error, Equatable {
    /// The server says this phone isn't signed in (signed out or deleted elsewhere).
    case signedOut
    case http(Int)
    case invalidResponse
}

/// A book on the cloud shelf, as listed.
struct ShelfEntry: Equatable {
    let id: UUID
    /// The server's time of its latest change, as it sent it.
    let modifiedAt: String
    let deleted: Bool
}

/// The account endpoints (backend/src/accountRoutes.ts).
protocol AccountAPI {
    func challenge() async throws -> String
    func signIn(identityToken: String, authorizationCode: String?, challenge: String) async throws -> (accountID: String, shelfID: String)
    func signOut() async throws
    /// Deletes the account and everything on the server for it. Returns
    /// whether Apple access was revoked ("revoked", "skipped", "failed").
    func deleteAccount() async throws -> String
    func shelf(_ shelfID: String) async throws -> [ShelfEntry]
    /// The book's stored JSON and cover; nil if it was deleted or isn't there.
    func book(_ id: UUID, shelf: String) async throws -> (json: Data, cover: Data?)?
    /// Returns the server's time for the change.
    func putBook(_ id: UUID, shelf: String, json: Data, cover: Data?, modifiedAt: Date) async throws -> String
    func deleteBook(_ id: UUID, shelf: String, modifiedAt: Date) async throws
}

extension BackendHTTP {
    /// A JSON request with any method; the response body as raw data.
    func send(_ method: String, _ path: String, json: Any? = nil, bearer: String?) async throws -> (Int, Data) {
        let parts = path.split(separator: "?", maxSplits: 1).map(String.init)
        var url = baseURL.appendingPathComponent(parts[0])
        if parts.count == 2, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) {
            components.percentEncodedQuery = parts[1]
            url = components.url ?? url
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        if let json {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: json)
        }
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        return (http.statusCode, data)
    }
}

/// `AccountAPI` over the PageChime backend, with the device's session.
final class BackendAccountAPI: AccountAPI {
    private let backend: Backend

    init(backend: Backend) {
        self.backend = backend
    }

    private static let formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    /// An authorized request; 403 "signed_out" becomes `AccountError.signedOut`.
    /// With `newSession`, the session used is dropped afterwards, since the
    /// server's next one carries the change of account.
    func call(
        _ method: String, _ path: String, json: Any? = nil, http: BackendHTTP? = nil, newSession: Bool = false
    ) async throws -> [String: Any] {
        let client = http ?? backend.downloads
        var used: String?
        let (status, data) = try await backend.authorized { token in
            used = token
            return try await client.send(method, path, json: json, bearer: token)
        }
        if newSession, let used { await backend.sessions.invalidate(used) }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        if status == 403, body["code"] as? String == "signed_out" { throw AccountError.signedOut }
        if status != 200, let code = (body["code"] as? String).flatMap(FamilyError.init(rawValue:)) { throw code }
        guard status == 200 else { throw AccountError.http(status) }
        return body
    }

    func challenge() async throws -> String {
        let (status, body) = try await backend.api.post("/v1/challenge")
        guard status == 200, let challenge = body["challenge"] as? String else { throw AccountError.http(status) }
        return challenge
    }

    func signIn(identityToken: String, authorizationCode: String?, challenge: String) async throws -> (accountID: String, shelfID: String) {
        var json: [String: Any] = ["identityToken": identityToken, "challenge": challenge]
        if let authorizationCode { json["authorizationCode"] = authorizationCode }
        let body = try await call("POST", "/v1/auth/apple", json: json, newSession: true)
        guard let account = body["account"] as? [String: Any], let id = account["id"] as? String,
              let shelves = account["shelves"] as? [[String: Any]],
              let shelf = shelves.first(where: { $0["kind"] as? String == "personal" })?["id"] as? String
        else { throw AccountError.invalidResponse }
        return (id, shelf)
    }

    func signOut() async throws {
        _ = try await call("POST", "/v1/auth/signout", newSession: true)
    }

    func deleteAccount() async throws -> String {
        let body = try await call("DELETE", "/v1/account", newSession: true)
        guard body["deleted"] as? Bool == true else { throw AccountError.invalidResponse }
        return body["appleAccess"] as? String ?? "skipped"
    }

    func shelf(_ shelfID: String) async throws -> [ShelfEntry] {
        let body = try await call("GET", "/v1/shelves/\(shelfID)/books")
        guard let books = body["books"] as? [[String: Any]] else { throw AccountError.invalidResponse }
        return books.compactMap { entry in
            guard let id = (entry["id"] as? String).flatMap(UUID.init(uuidString:)),
                  let modifiedAt = entry["modifiedAt"] as? String else { return nil }
            return ShelfEntry(id: id, modifiedAt: modifiedAt, deleted: entry["deleted"] as? Bool ?? false)
        }
    }

    func book(_ id: UUID, shelf: String) async throws -> (json: Data, cover: Data?)? {
        let body: [String: Any]
        do {
            body = try await call("GET", "/v1/shelves/\(shelf)/books/\(id.uuidString)")
        } catch AccountError.http(404) {
            return nil
        }
        guard body["deleted"] as? Bool != true, let book = body["book"], JSONSerialization.isValidJSONObject(book) else { return nil }
        let cover = (body["cover"] as? String).flatMap { Data(base64Encoded: $0) }
        return (try JSONSerialization.data(withJSONObject: book), cover)
    }

    func putBook(_ id: UUID, shelf: String, json: Data, cover: Data?, modifiedAt: Date) async throws -> String {
        var payload: [String: Any] = [
            "modifiedAt": Self.formatter.string(from: modifiedAt),
            "book": try JSONSerialization.jsonObject(with: json),
        ]
        if let cover { payload["cover"] = cover.base64EncodedString() }
        let body = try await call("PUT", "/v1/shelves/\(shelf)/books/\(id.uuidString)", json: payload)
        guard let serverTime = body["modifiedAt"] as? String else { throw AccountError.invalidResponse }
        return serverTime
    }

    func deleteBook(_ id: UUID, shelf: String, modifiedAt: Date) async throws {
        let time = Self.formatter.string(from: modifiedAt).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        _ = try await call("DELETE", "/v1/shelves/\(shelf)/books/\(id.uuidString)?modifiedAt=\(time)")
    }
}

/// Keeps the bookshelf on this phone and the account's cloud shelf the same:
/// books saved or deleted here go up, books from the account's other devices
/// come down. The latest change to a book wins, wherever it was made.
///
/// Uploaded: each book as stored (title, ISBN, every page's text and sound
/// plan, what was marked wrong) and its small cover. Reading records (the
/// words heard) stay on the phone.
@MainActor
final class ShelfSync {
    struct Ledger: Codable, Equatable {
        /// Changed here and not yet uploaded, with when.
        var dirty: [UUID: Date] = [:]
        /// Deleted here and not yet deleted on the server.
        var deleted: [UUID: Date] = [:]
        /// The server's time of the version this phone has.
        var synced: [UUID: String] = [:]
        /// The shelf this ledger is for (nil: the one first synced).
        var shelf: String?
        /// Make the shelf match this phone in the next round: a book the
        /// phone doesn't have is deleted on the shelf, not brought down. Set
        /// when this phone goes back to the account's own shelf after a
        /// family, where it may have deleted books that are still there.
        var mirror: Bool?
    }

    private(set) var ledger: Ledger
    private let store: BookStore
    private let api: AccountAPI
    private let ledgerURL: URL
    private var running: Task<Bool, Error>?
    private var rerun = false

    init(store: BookStore, api: AccountAPI, ledgerURL: URL) {
        self.store = store
        self.api = api
        self.ledgerURL = ledgerURL
        ledger = (try? Data(contentsOf: ledgerURL)).flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger()
    }

    var hasPendingChanges: Bool { !ledger.dirty.isEmpty || !ledger.deleted.isEmpty }

    func note(_ change: BookStore.Change) {
        switch change {
        case .saved(let id):
            ledger.deleted[id] = nil
            ledger.dirty[id] = Date()
        case .deleted(let id):
            ledger.dirty[id] = nil
            ledger.deleted[id] = Date()
        }
        save()
    }

    /// Every book on this phone goes up (on signing in).
    func uploadEverything() {
        for book in store.all() {
            ledger.dirty[book.id] = store.modifiedAt(book.id) ?? Date()
        }
        save()
    }

    /// Starts syncing another shelf (joining or leaving a family): every
    /// book on this phone goes up to it. With `mirror`, the shelf then loses
    /// the books this phone doesn't have; without, its books come down.
    func switchShelf(to shelf: String, mirror: Bool) {
        running?.cancel()
        running = nil
        rerun = false
        ledger = Ledger(shelf: shelf, mirror: mirror ? true : nil)
        uploadEverything()
    }

    /// Forgets the account's shelf (signed out); the books stay on the phone.
    func reset() {
        running?.cancel()
        running = nil
        ledger = Ledger()
        try? FileManager.default.removeItem(at: ledgerURL)
    }

    /// Uploads this phone's changes, then brings down the others'. Returns
    /// whether books on this phone changed. Calls while one runs wait for it
    /// and one more round.
    @discardableResult
    func sync(shelf: String) async throws -> Bool {
        if ledger.shelf != shelf {
            if ledger.shelf == nil {
                ledger.shelf = shelf
                save()
            } else {
                switchShelf(to: shelf, mirror: false)
            }
        }
        if let running {
            rerun = true
            return try await running.value
        }
        let task = Task { () throws -> Bool in
            var changed = try await self.round(shelf: shelf)
            while self.rerun {
                self.rerun = false
                changed = try await self.round(shelf: shelf) || changed
            }
            return changed
        }
        running = task
        defer { if running == task { running = nil } }
        return try await task.value
    }

    private func round(shelf: String) async throws -> Bool {
        if !ledger.dirty.isEmpty { try await mergeChangedElsewhere(shelf: shelf) }
        for (id, at) in ledger.deleted {
            try Task.checkCancellation()
            try await api.deleteBook(id, shelf: shelf, modifiedAt: at)
            try still(on: shelf)
            if ledger.deleted[id] == at { ledger.deleted[id] = nil }
            ledger.synced[id] = nil
            save()
        }
        for (id, at) in ledger.dirty {
            try Task.checkCancellation()
            guard let json = store.data(of: id) else {
                ledger.dirty[id] = nil
                continue
            }
            let serverTime = try await api.putBook(id, shelf: shelf, json: json, cover: store.coverData(for: id), modifiedAt: at)
            try still(on: shelf)
            if ledger.dirty[id] == at { ledger.dirty[id] = nil }
            // If the server had a newer version, its time differs from this
            // one, and it's brought down below.
            ledger.synced[id] = serverTime
            save()
        }

        var changed = false
        let entries = try await api.shelf(shelf)
        for entry in entries {
            try still(on: shelf)
            guard ledger.dirty[entry.id] == nil, ledger.deleted[entry.id] == nil,
                  ledger.synced[entry.id] != entry.modifiedAt else { continue }
            if ledger.mirror == true, !entry.deleted, store.data(of: entry.id) == nil {
                // Deleted here while syncing another shelf: delete it there too.
                let after = BackendAccountAPI.parseDate(entry.modifiedAt).map { $0.addingTimeInterval(0.001) } ?? Date()
                try await api.deleteBook(entry.id, shelf: shelf, modifiedAt: max(Date(), after))
                try still(on: shelf)
                ledger.synced[entry.id] = nil
                save()
                continue
            }
            if entry.deleted {
                if store.data(of: entry.id) != nil {
                    store.remove(entry.id)
                    changed = true
                }
            } else if let remote = try await api.book(entry.id, shelf: shelf) {
                try still(on: shelf)
                // A change made here while downloading wins.
                guard ledger.dirty[entry.id] == nil, ledger.deleted[entry.id] == nil else { continue }
                if store.restore(json: remote.json, cover: remote.cover) { changed = true }
            }
            ledger.synced[entry.id] = entry.modifiedAt
            save()
        }
        if ledger.mirror == true {
            ledger.mirror = nil
            save()
        }
        return changed
    }

    /// A book changed here that another phone changed too since this phone
    /// last synced it: the two are merged before this one goes up, so
    /// neither phone's edit (a sound marked wrong, an improved plan) is lost.
    private func mergeChangedElsewhere(shelf: String) async throws {
        let entries = try await api.shelf(shelf)
        try still(on: shelf)
        for entry in entries where !entry.deleted {
            guard ledger.dirty[entry.id] != nil, let synced = ledger.synced[entry.id], synced != entry.modifiedAt,
                  let local = store.book(entry.id) else { continue }
            guard let remoteData = try await api.book(entry.id, shelf: shelf) else { continue }
            try still(on: shelf)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            guard let remote = try? decoder.decode(StoredBook.self, from: remoteData.json),
                  let current = store.book(entry.id), current == local else { continue }
            store.write(StoredBook.merged(local: local, remote: remote))
            // Newer than the server's copy, so the merge is kept.
            ledger.dirty[entry.id] = Date()
            save()
        }
    }

    /// Stops a round whose shelf was switched (or reset) while it waited on the server.
    private func still(on shelf: String) throws {
        try Task.checkCancellation()
        if ledger.shelf != shelf { throw CancellationError() }
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: ledgerURL, options: [.atomic, .completeFileProtection])
    }
}

extension Notification.Name {
    /// Books came down from the cloud shelf; the shelf on screen should reload.
    static let shelfRestored = Notification.Name("PageChime.shelfRestored")
}

/// The optional account (Sign in with Apple). Signed out, everything works
/// as it always has and the bookshelf stays on this phone.
@MainActor
final class AccountStore: ObservableObject {
    enum SyncState: Equatable {
        case idle
        case syncing
        case synced(Date)
        /// Couldn't reach the server; tried again later.
        case failed
    }

    static let shared = AccountStore.forLaunch()

    @Published private(set) var account: SignedInAccount?
    @Published private(set) var syncState: SyncState = .idle
    /// The family this account is in, as last heard from the server (stage G).
    @Published private(set) var family: Family?
    /// An invite link or code opened in the app, waiting to be accepted.
    @Published var pendingInvite: PendingInvite?

    /// Nil when there's no backend: signing in isn't offered.
    private let api: AccountAPI?
    private let store: BookStore
    private let defaults: UserDefaults
    let sync: ShelfSync?
    /// Whether Apple still allows the app for this Apple user ID (nil: can't tell).
    private let appleCredentialValid: (String) async -> Bool?
    private var syncWorkItem: DispatchWorkItem?
    private var revokedObserver: NSObjectProtocol?
    /// Waits this long after a change on the shelf before uploading it.
    var syncDelay: TimeInterval = 2

    static let accountDefaultsKey = "signedInAccount"
    static let familyDefaultsKey = "signedInFamily"

    init(
        api: AccountAPI?,
        store: BookStore,
        defaults: UserDefaults = .standard,
        ledgerURL: URL,
        appleCredentialValid: @escaping (String) async -> Bool? = AccountStore.appleCredentialState
    ) {
        self.api = api
        self.store = store
        self.defaults = defaults
        self.appleCredentialValid = appleCredentialValid
        sync = api.map { ShelfSync(store: store, api: $0, ledgerURL: ledgerURL) }
        account = defaults.data(forKey: Self.accountDefaultsKey).flatMap { try? JSONDecoder().decode(SignedInAccount.self, from: $0) }
        family = defaults.data(forKey: Self.familyDefaultsKey).flatMap { try? JSONDecoder().decode(Family.self, from: $0) }
        store.onChange = { [weak self] change in
            Task { @MainActor in self?.bookChanged(change) }
        }
        revokedObserver = NotificationCenter.default.addObserver(
            forName: ASAuthorizationAppleIDProvider.credentialRevokedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.checkAppleCredential() }
        }
    }

    deinit {
        if let revokedObserver { NotificationCenter.default.removeObserver(revokedObserver) }
    }

    private static func forLaunch() -> AccountStore {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let ledger = support.appendingPathComponent("ShelfSync.json")
        #if DEBUG
        if let fake = UITestAccountAPI.forLaunch() {
            let store = AccountStore(api: fake, store: .shared, ledgerURL: ledger, appleCredentialValid: { _ in true })
            if fake.startSignedIn, store.account == nil {
                store.adopt(SignedInAccount(id: "acct_uitest", shelfID: "shelf_uitest0000000000", appleUserID: "uitest", appleName: "Alex"))
            }
            return store
        }
        #endif
        return AccountStore(api: Backend.shared.map(BackendAccountAPI.init), store: .shared, ledgerURL: ledger)
    }

    /// Signing in is offered (a backend is configured).
    var isAvailable: Bool { api != nil }
    var isSignedIn: Bool { account != nil }

    // MARK: - Signing in

    /// A fresh server challenge; its hash goes in the Apple ID request as
    /// the nonce, so the identity token can only be used once, by us.
    func challenge() async throws -> String {
        guard let api else { throw BackendError.notConfigured }
        return try await api.challenge()
    }

    /// The nonce for an Apple ID request: the hex SHA-256 of the challenge.
    static func nonce(for challenge: String) -> String {
        SHA256.hash(data: Data(challenge.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func signIn(with credential: ASAuthorizationAppleIDCredential, challenge: String) async throws {
        guard let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) else {
            throw AccountError.invalidResponse
        }
        try await signIn(
            identityToken: token,
            authorizationCode: credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) },
            appleUserID: credential.user,
            challenge: challenge,
            name: Self.displayName(credential.fullName)
        )
    }

    /// Apple gives the name only the first time an Apple ID signs in to the
    /// app, and only if the parent left it in.
    static func displayName(_ components: PersonNameComponents?) -> String? {
        guard let components else { return nil }
        let name = PersonNameComponentsFormatter.localizedString(from: components, style: .default)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : String(name.prefix(40))
    }

    func signIn(identityToken: String, authorizationCode: String?, appleUserID: String, challenge: String, name: String? = nil) async throws {
        guard let api else { throw BackendError.notConfigured }
        let (id, shelf) = try await api.signIn(identityToken: identityToken, authorizationCode: authorizationCode, challenge: challenge)
        // Signing in again on this phone keeps a name Apple gave before.
        let keptName = account?.id == id ? account?.appleName : nil
        adopt(SignedInAccount(id: id, shelfID: shelf, appleUserID: appleUserID, appleName: name ?? keptName))
        sync?.uploadEverything()
        // Already in a family (joined on another phone)? Sync its shelf.
        await refreshFamily(syncAfterSwitch: false)
        await syncNow()
    }

    private func adopt(_ account: SignedInAccount) {
        self.account = account
        defaults.set(try? JSONEncoder().encode(account), forKey: Self.accountDefaultsKey)
    }

    /// Signs this phone out. Its books stay here and stop syncing.
    func signOut() async {
        try? await api?.signOut()
        forgetAccount()
    }

    /// Deletes the account and all its data on the server, then signs out.
    /// The books on this phone stay, as if never signed in.
    func deleteAccount() async throws {
        guard let api, account != nil else { return }
        do {
            let appleAccess = try await api.deleteAccount()
            if appleAccess != "revoked" { print("AccountStore: account deleted; Apple access \(appleAccess)") }
        } catch AccountError.signedOut {
            // Already gone (deleted from another device).
        }
        forgetAccount()
    }

    private func forgetAccount() {
        syncWorkItem?.cancel()
        sync?.reset()
        account = nil
        family = nil
        syncState = .idle
        defaults.removeObject(forKey: Self.accountDefaultsKey)
        defaults.removeObject(forKey: Self.familyDefaultsKey)
    }

    // MARK: - The family (stage G)

    /// Nil when there's no backend.
    var familyAPI: FamilyAPI? { api as? FamilyAPI }

    /// Takes the family as the server sent it. Joining one, this phone's
    /// books go up to its shelf and the family's come down; leaving it (or
    /// being removed, or the family dissolved), the phone keeps the books it
    /// has and the account's own shelf is made to match them.
    func applyFamily(_ family: Family?) {
        guard var account else { return }
        self.family = family
        if let family, let data = try? JSONEncoder().encode(family) {
            defaults.set(data, forKey: Self.familyDefaultsKey)
        } else {
            defaults.removeObject(forKey: Self.familyDefaultsKey)
        }
        guard account.familyID != family?.id else { return }
        account.familyID = family?.id
        adopt(account)
        sync?.switchShelf(to: account.activeShelfID, mirror: family == nil)
    }

    /// Asks the server which family the account is in now (joined, left or
    /// removed on another phone). Keeps what it knew if it can't reach it.
    func refreshFamily(syncAfterSwitch: Bool = true) async {
        guard let familyAPI, let before = account else { return }
        do {
            let family = try await familyAPI.family()
            guard account?.id == before.id else { return }
            applyFamily(family)
            if syncAfterSwitch, account?.activeShelfID != before.activeShelfID { await syncNow() }
        } catch AccountError.signedOut {
            forgetAccount()
        } catch {
            print("AccountStore: couldn't refresh the family: \(error)")
        }
    }

    // MARK: - Keeping the shelf in sync

    private func bookChanged(_ change: BookStore.Change) {
        guard account != nil, let sync else { return }
        sync.note(change)
        syncWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            Task { await self?.syncNow() }
        }
        syncWorkItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + syncDelay, execute: item)
    }

    func syncNow() async {
        guard let account, let sync else { return }
        syncState = .syncing
        do {
            if try await sync.sync(shelf: account.activeShelfID) {
                NotificationCenter.default.post(name: .shelfRestored, object: nil)
            }
            if self.account == account { syncState = .synced(Date()) }
        } catch AccountError.signedOut {
            // Signed out or deleted from another device.
            forgetAccount()
        } catch is CancellationError {
            // Signed out meanwhile, or switched to another shelf.
        } catch AccountError.http(404) where account.familyID != nil {
            // No longer in the family (removed, or it was dissolved)?
            if self.account == account { syncState = .failed }
            await refreshFamily()
        } catch {
            print("AccountStore: sync failed: \(error)")
            if self.account == account { syncState = .failed }
        }
    }

    /// On launch and each return to the app: still allowed by Apple? Then sync.
    func appBecameActive() async {
        guard account != nil else { return }
        await checkAppleCredential()
        await refreshFamily(syncAfterSwitch: false)
        await syncNow()
    }

    /// Signs out if the Apple ID stopped allowing the app (in iOS Settings, or
    /// signed out of the Apple ID).
    func checkAppleCredential() async {
        guard let account else { return }
        if await appleCredentialValid(account.appleUserID) == false {
            await signOut()
        }
    }

    nonisolated static func appleCredentialState(_ userID: String) async -> Bool? {
        guard let state = try? await ASAuthorizationAppleIDProvider().credentialState(forUserID: userID) else { return nil }
        switch state {
        case .authorized: return true
        case .revoked, .notFound: return false
        default: return nil
        }
    }
}

#if DEBUG
/// The account server, faked for UI tests (`UITEST_ACCOUNT` = "signed-out" or
/// "signed-in"): every call succeeds and the shelf stays empty.
final class UITestAccountAPI: AccountAPI {
    let startSignedIn: Bool
    /// The family (Family.swift fakes its endpoints).
    var fakeFamily: Family?
    /// "signed-in-free": nobody in the family subscribes, so creating a
    /// family and inviting are refused.
    var withoutPlus = false

    init(startSignedIn: Bool) {
        self.startSignedIn = startSignedIn
    }

    /// "signed-in-family": signed in, owning a family with one other member.
    static func forLaunch() -> UITestAccountAPI? {
        guard UITestHooks.isActive, let mode = ProcessInfo.processInfo.environment["UITEST_ACCOUNT"] else { return nil }
        let fake = UITestAccountAPI(startSignedIn: mode.hasPrefix("signed-in"))
        fake.withoutPlus = mode == "signed-in-free"
        if mode == "signed-in-family" {
            fake.fakeFamily = Family(
                id: "shelf_uitestfamily00000", role: "owner",
                members: [
                    Family.Member(id: "mbr_uitest_me_000000", name: "Alex", number: 1, role: "owner", you: true),
                    Family.Member(id: "mbr_uitest_other_0000", name: nil, number: 2, role: "member", you: false),
                ],
                openInvites: 0, limit: 6
            )
        }
        return fake
    }

    func challenge() async throws -> String { "uitest-challenge" }
    func signIn(identityToken _: String, authorizationCode _: String?, challenge _: String) async throws -> (accountID: String, shelfID: String) {
        ("acct_uitest", "shelf_uitest0000000000")
    }
    func signOut() async throws {}
    func deleteAccount() async throws -> String { "revoked" }
    func shelf(_: String) async throws -> [ShelfEntry] { [] }
    func book(_: UUID, shelf _: String) async throws -> (json: Data, cover: Data?)? { nil }
    func putBook(_: UUID, shelf _: String, json _: Data, cover _: Data?, modifiedAt: Date) async throws -> String {
        ISO8601DateFormatter().string(from: modifiedAt)
    }
    func deleteBook(_: UUID, shelf _: String, modifiedAt _: Date) async throws {}
}
#endif
