import CryptoKit
import XCTest
@testable import PageChime

final class BackendSoundMatcherTests: XCTestCase {
    private let baseURL = URL(string: "https://api.test")!
    private var defaults: UserDefaults!
    private var defaultsName: String!

    override func setUp() {
        super.setUp()
        StubServer.reset()
        defaultsName = "BackendSoundMatcherTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: defaultsName)
        StubServer.reset()
        super.tearDown()
    }

    private var urlSession: URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubServer.self]
        return URLSession(configuration: config)
    }

    private func provider(attest: FakeAttest = FakeAttest(supported: false), allowDev: Bool = true) -> AppAttestSessionProvider {
        AppAttestSessionProvider(
            http: BackendHTTP(baseURL: baseURL, session: urlSession),
            attest: attest,
            defaults: defaults,
            allowDevSessions: allowDev
        )
    }

    private func matcher(sessions: SessionProviding? = nil) -> BackendSoundMatcher {
        BackendSoundMatcher(backend: Backend(
            baseURL: baseURL, apiSession: urlSession, downloadSession: urlSession,
            sessions: sessions ?? provider()
        ))
    }

    // MARK: - Page Analysis

    func testAnalyzePageSendsPageTextAndParsesCues() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze-page"] = { request in
            XCTAssertEqual(request.body["text"] as? String, "Knock, knock! The wolf howled.")
            XCTAssertNil(request.body["image"], "No picture, no image field")
            return (200, [
                "cues": [["id": "door_knock", "trigger": "Knock, knock"], ["id": "wolf_howl"], ["id": "wolf_howl", "trigger": "wolf howled"]],
                "ambience": ["night_ambience"],
                "ambienceSeconds": 45,
            ])
        }

        let page = try await matcher().analyzePage(PageAnalysisRequest(text: "Knock, knock! The wolf howled."))
        XCTAssertEqual(page.cues.map(\.id), ["door_knock", "wolf_howl"], "Cues without a trigger are dropped")
        XCTAssertEqual(page.ambience, ["night_ambience"])
        XCTAssertEqual(page.ambienceSeconds, 45)
        XCTAssertEqual(page.upcoming, [])
        XCTAssertEqual(page.elements, [])
        XCTAssertNil(page.arrival)
    }

    func testAnalyzePageSendsPictureOverviewAndNeighbours() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        let picture = Data([0xFF, 0xD8, 0xFF, 0xE0])
        StubServer.routes["/v1/analyze-page"] = { request in
            XCTAssertEqual(request.body["image"] as? String, picture.base64EncodedString())
            XCTAssertEqual(request.body["overview"] as? String, "Characters: duck (duck_quack).")
            XCTAssertEqual(request.body["next"] as? String, "Then it rained.")
            XCTAssertEqual(request.body["pageNumber"] as? Int, 3)
            return (200, ["ambience": ["rain_light"], "elements": ["duck_quack"], "arrival": "thunder"])
        }

        let page = try await matcher().analyzePage(PageAnalysisRequest(
            text: "", next: "Then it rained.", overview: "Characters: duck (duck_quack).", pageNumber: 3, picture: picture
        ))
        XCTAssertEqual(page.ambience, ["rain_light"])
        XCTAssertEqual(page.elements, ["duck_quack"])
        XCTAssertEqual(page.arrival, "thunder")
    }

    func testOverviewSendsEveryPage() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/book/overview"] = { request in
            XCTAssertEqual(request.body["pages"] as? [String], ["One.", "", "Three."])
            return (200, ["brief": "Characters: duck (duck_quack).", "sounds": ["duck_quack"]])
        }

        let overview = try await matcher().overview(of: ["One.", "", "Three."])
        XCTAssertEqual(overview, BookOverview(brief: "Characters: duck (duck_quack).", sounds: ["duck_quack"]))
    }

    // MARK: - Analysis

    func testAnalyzeSendsTextWithTokenAndParsesResult() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in
            (200, [
                "sounds": [["id": "owl_hoot", "trigger": "an owl"]],
                "ambience": ["night_ambience", "not_in_app"],
                "upcoming": ["wolf_howl"],
            ])
        }

        let result = try await matcher().analyze(text: "an owl hooted", context: "it was night")

        XCTAssertEqual(result.sounds.map(\.id), ["owl_hoot"])
        XCTAssertEqual(result.sounds.first?.trigger, "an owl")
        // Unknown ids pass through; the view model filters what it can't play.
        XCTAssertEqual(result.ambience, ["night_ambience", "not_in_app"])
        XCTAssertEqual(result.upcoming, ["wolf_howl"])

        let request = try XCTUnwrap(StubServer.requests.last { $0.path == "/v1/analyze" })
        XCTAssertEqual(request.authorization, "Bearer T1")
        XCTAssertEqual(request.body["text"] as? String, "an owl hooted")
        XCTAssertEqual(request.body["context"] as? String, "it was night")
    }

    func testNullAmbienceStaysNil() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in (200, ["sounds": [], "ambience": NSNull()]) }

        let result = try await matcher().analyze(text: "hello", context: "")
        XCTAssertNil(result.ambience)
        XCTAssertEqual(result.upcoming, [], "Older servers send no upcoming list")
        XCTAssertEqual(result.missing, [])
    }

    func testPhrasesWithNoSoundYetAreParsed() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in
            (200, ["sounds": [], "missing": [["kind": "oneShot", "trigger": "the seal barked"], ["kind": "ambience"]]])
        }

        let result = try await matcher().analyze(text: "the seal barked", context: "")
        XCTAssertEqual(result.missing, ["the seal barked", ""])
    }

    func testExpiredTokenIsRefreshedOnce() async throws {
        var issued = 0
        StubServer.routes["/v1/dev-session"] = { _ in
            issued += 1
            return (200, ["token": "T\(issued)", "expiresIn": 3600])
        }
        StubServer.routes["/v1/analyze"] = { request in
            request.authorization == "Bearer T2" ? (200, ["sounds": []]) : (401, ["error": "expired"])
        }

        _ = try await matcher().analyze(text: "hello", context: "")
        XCTAssertEqual(issued, 2)
        XCTAssertEqual(StubServer.requests.filter { $0.path == "/v1/analyze" }.count, 2)
    }

    func testServerErrorIsThrown() async {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in (504, ["error": "model timed out"]) }

        do {
            _ = try await matcher().analyze(text: "hello", context: "")
            XCTFail("Expected an error")
        } catch BackendError.http(let code) {
            XCTAssertEqual(code, 504)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testTheSubscriptionsMonthlyLimitComesWithItsDate() async {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in
            (429, ["error": "used up", "code": "plan_limit", "resetsAt": "2027-01-01T00:00:00.000Z"])
        }
        do {
            _ = try await matcher().analyze(text: "hello", context: "")
            XCTFail("Expected an error")
        } catch BackendError.planLimit(let until) {
            XCTAssertEqual(until, Date(timeIntervalSince1970: 1_798_761_600))
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        XCTAssertEqual(BackendSoundMatcher.parseDate("2027-01-01T00:00:00Z"), Date(timeIntervalSince1970: 1_798_761_600))
        XCTAssertNil(BackendSoundMatcher.parseDate("next month"))
    }

    func testTheDailyLimitIsToldApartFromOtherRefusals() async {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        StubServer.routes["/v1/analyze"] = { _ in (429, ["error": "daily limit reached", "code": "daily_limit"]) }
        StubServer.routes["/v1/analyze-page"] = { _ in (429, ["error": "rate limited"]) }
        do {
            _ = try await matcher().analyze(text: "hello", context: "")
            XCTFail("Expected an error")
        } catch BackendError.dailyLimit {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
        do {
            _ = try await matcher().analyzePage(PageAnalysisRequest(
                text: "hello", context: "", next: "", overview: "", pageNumber: 1, picture: nil, isbn: nil, language: .english
            ))
            XCTFail("Expected an error")
        } catch BackendError.http(let code) {
            XCTAssertEqual(code, 429, "A plain rate limit stays a plain rate limit")
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testMissingBackendURLMeansNotConfigured() async {
        let matcher = BackendSoundMatcher(backend: nil)
        do {
            _ = try await matcher.analyze(text: "hello", context: "")
            XCTFail("Expected an error")
        } catch BackendError.notConfigured {
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    // MARK: - Sessions

    func testSessionTokenIsReused() async throws {
        StubServer.routes["/v1/dev-session"] = { _ in (200, ["token": "T1", "expiresIn": 3600]) }
        let sessions = provider()

        let first = try await sessions.token()
        let second = try await sessions.token()

        XCTAssertEqual(first, second)
        XCTAssertEqual(StubServer.requests.count, 1)
    }

    func testReleaseBuildWithoutAppAttestFails() async {
        do {
            _ = try await provider(allowDev: false).token()
            XCTFail("Expected an error")
        } catch BackendError.attestationUnsupported {
            XCTAssertTrue(StubServer.requests.isEmpty)
        } catch {
            XCTFail("Unexpected error \(error)")
        }
    }

    func testNewDeviceAttestsKeyAndStoresIt() async throws {
        let attest = FakeAttest(supported: true)
        StubServer.routes["/v1/challenge"] = { _ in (200, ["challenge": "C1"]) }
        StubServer.routes["/v1/attest"] = { _ in (200, ["token": "A1", "expiresIn": 3600]) }

        let token = try await provider(attest: attest).token()

        XCTAssertEqual(token, "A1")
        XCTAssertEqual(defaults.string(forKey: AppAttestSessionProvider.keyIdDefaultsKey), "KEY-1")
        XCTAssertEqual(attest.attestedHashes, [Data(SHA256.hash(data: Data("C1".utf8)))])

        let request = try XCTUnwrap(StubServer.requests.last)
        XCTAssertEqual(request.body["keyId"] as? String, "KEY-1")
        XCTAssertEqual(request.body["challenge"] as? String, "C1")
        XCTAssertEqual(request.body["attestation"] as? String, Data("attestation".utf8).base64EncodedString())
    }

    func testKnownDeviceSignsAssertion() async throws {
        defaults.set("KEY-0", forKey: AppAttestSessionProvider.keyIdDefaultsKey)
        let attest = FakeAttest(supported: true)
        StubServer.routes["/v1/challenge"] = { _ in (200, ["challenge": "C2"]) }
        StubServer.routes["/v1/assert"] = { _ in (200, ["token": "S1", "expiresIn": 3600]) }

        let token = try await provider(attest: attest).token()

        XCTAssertEqual(token, "S1")
        XCTAssertEqual(attest.assertedKeys, ["KEY-0"])
        XCTAssertTrue(attest.attestedHashes.isEmpty)
    }

    func testUnknownKeyIsReplacedWithNewAttestation() async throws {
        defaults.set("KEY-0", forKey: AppAttestSessionProvider.keyIdDefaultsKey)
        let attest = FakeAttest(supported: true)
        StubServer.routes["/v1/challenge"] = { _ in (200, ["challenge": "C3"]) }
        StubServer.routes["/v1/assert"] = { _ in (404, ["error": "unknown key"]) }
        StubServer.routes["/v1/attest"] = { _ in (200, ["token": "A2", "expiresIn": 3600]) }

        let token = try await provider(attest: attest).token()

        XCTAssertEqual(token, "A2")
        XCTAssertEqual(defaults.string(forKey: AppAttestSessionProvider.keyIdDefaultsKey), "KEY-1")
    }
}

// MARK: - Fakes

private final class FakeAttest: AppAttesting, @unchecked Sendable {
    let isSupported: Bool
    private(set) var attestedHashes: [Data] = []
    private(set) var assertedKeys: [String] = []
    private var generated = 0

    init(supported: Bool) { isSupported = supported }

    func generateKey() async throws -> String {
        generated += 1
        return "KEY-\(generated)"
    }

    func attestKey(_ keyId: String, clientDataHash: Data) async throws -> Data {
        attestedHashes.append(clientDataHash)
        return Data("attestation".utf8)
    }

    func generateAssertion(_ keyId: String, clientDataHash: Data) async throws -> Data {
        assertedKeys.append(keyId)
        return Data("assertion".utf8)
    }
}
