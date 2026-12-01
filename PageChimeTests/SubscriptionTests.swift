import StoreKit
import StoreKitTest
import XCTest
@testable import PageChime

/// The server's side of the plan, recorded.
private final class FakePlanService: PlanServing, @unchecked Sendable {
    var plan = SubscriptionTests.plan(remaining: 2)
    var subscribedPlan = SubscriptionTests.plan(remaining: 0, subscribed: true)
    var submitError: Error?
    private(set) var submitted: [String] = []
    private(set) var tokens: [String?] = []
    private(set) var planCalls = 0

    func plan(deviceToken: String?) async throws -> PlanStatus {
        planCalls += 1
        tokens.append(deviceToken)
        return plan
    }

    func submit(transaction jws: String, deviceToken: String?) async throws -> PlanStatus {
        tokens.append(deviceToken)
        if let submitError { throw submitError }
        submitted.append(jws)
        return subscribedPlan
    }
}

private struct FixedDeviceToken: DeviceTokenProviding {
    func token() async -> String? { "device-token" }
}

/// StoreKit runs against StoreKit/PageChime.storekit (SKTestSession), so
/// none of this needs App Store Connect.
@MainActor
final class SubscriptionTests: XCTestCase {
    private var session: SKTestSession!
    private var service: FakePlanService!
    private var store: SubscriptionStore!

    nonisolated static func plan(remaining: Int, subscribed: Bool = false, enforced: Bool = true) -> PlanStatus {
        PlanStatus(
            subscribed: subscribed,
            subscription: subscribed ? .init(productId: "com.cliffdao.pagechime.plus.monthly", expiresAt: 2_000_000_000_000, trial: true) : nil,
            products: SubscriptionStore.productIDs,
            free: .init(
                provisional: true, enforced: enforced,
                bookScans: .init(limit: 3, used: 3 - remaining, remaining: remaining),
                liveReadings: .init(limit: 2, used: 0, remaining: 2)
            )
        )
    }

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PageChime", withExtension: "storekit"))
        session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        service = FakePlanService()
        store = SubscriptionStore(service: service, deviceToken: FixedDeviceToken())
    }

    override func tearDown() async throws {
        session.clearTransactions()
        session = nil
    }

    func testProductsComeFromTheConfigurationWithAOneWeekFreeTrial() async throws {
        await store.loadProducts()
        XCTAssertEqual(store.products.map(\.id), ["com.cliffdao.pagechime.plus.monthly", "com.cliffdao.pagechime.plus.yearly"], "Cheapest first")
        let monthly = try XCTUnwrap(store.products.first)
        XCTAssertEqual(monthly.type, .autoRenewable)
        XCTAssertEqual(monthly.subscription?.subscriptionPeriod.unit, .month)
        let trial = try XCTUnwrap(monthly.subscription?.introductoryOffer)
        XCTAssertEqual(trial.paymentMode, .freeTrial)
        XCTAssertEqual(trial.period.unit, .week)
        XCTAssertEqual(trial.period.value, 1)
        // Eligibility before buying isn't checked: the test session doesn't
        // reliably reset it between tests. After buying, it must be gone.
        XCTAssertFalse(store.productsUnavailable)
    }

    func testFreePlanShowsWhatsLeftAndAsksBeforeTheCameraWhenUsedUp() async throws {
        XCTAssertNil(store.freeScansLeft, "Unknown until the server answers")
        XCTAssertFalse(store.freeScansUsedUp, "Never blocks the camera without the server's word")

        await store.refresh()
        XCTAssertEqual(service.tokens, ["device-token"], "DeviceCheck token goes along")
        XCTAssertEqual(store.freeScansLeft, 2)
        XCTAssertEqual(store.freeScansPerMonth, 3)
        XCTAssertFalse(store.freeScansUsedUp)
        XCTAssertFalse(store.isSubscribed)

        service.plan = Self.plan(remaining: 0)
        await store.refresh()
        XCTAssertTrue(store.freeScansUsedUp)

        service.plan = Self.plan(remaining: 0, enforced: false)
        await store.refresh()
        XCTAssertFalse(store.freeScansUsedUp, "Limits switched off on the server")
    }

    func testBuyingTheTrialSendsTheSignedTransactionToTheServerOnce() async throws {
        await store.loadProducts()
        let monthly = try XCTUnwrap(store.products.first)
        let bought = try await store.purchase(monthly)
        XCTAssertTrue(bought)

        XCTAssertEqual(store.entitledProductID, "com.cliffdao.pagechime.plus.monthly")
        XCTAssertTrue(store.isInTrial)
        XCTAssertNotNil(store.renewsOrEnds)
        XCTAssertTrue(store.isSubscribed)
        XCTAssertNil(store.freeScansLeft, "No free count when subscribed")
        XCTAssertFalse(store.freeScansUsedUp)
        XCTAssertEqual(service.submitted.count, 1)
        XCTAssertEqual(service.submitted.first?.split(separator: ".").count, 3, "A JWS for the server to verify")

        await store.refresh()
        XCTAssertEqual(service.submitted.count, 1, "The same transaction isn't sent again")
        XCTAssertTrue(store.isSubscribed)

        await store.loadProducts()
        XCTAssertFalse(store.isEligibleForTrial, "One trial per Apple ID")
    }

    func testACancelledTrialThatRunsOutGoesBackToTheFreePlan() async throws {
        // Time runs fast: the trial ends within seconds.
        session.timeRate = .oneRenewalEveryTwoSeconds
        defer { session.timeRate = .realTime }
        await store.loadProducts()
        try await store.purchase(XCTUnwrap(store.products.first))
        XCTAssertTrue(store.isSubscribed)

        // Cancelled during the trial.
        let id = try await XCTUnwrapAsync(await latestTransactionID())
        try session.disableAutoRenewForTransaction(identifier: UInt(id))
        service.plan = Self.plan(remaining: 3)
        try await refreshUntil { self.store.entitledProductID == nil }
        XCTAssertFalse(store.isSubscribed)
        XCTAssertEqual(store.freeScansLeft, 3)
    }

    func testARefundGoesBackToTheFreePlan() async throws {
        await store.loadProducts()
        try await store.purchase(XCTUnwrap(store.products.first))
        XCTAssertTrue(store.isSubscribed)

        let id = try await XCTUnwrapAsync(await latestTransactionID())
        try session.refundTransaction(identifier: UInt(id))
        service.plan = Self.plan(remaining: 3)
        try await refreshUntil { self.store.entitledProductID == nil }
        XCTAssertFalse(store.isSubscribed)
    }

    private func latestTransactionID() async -> UInt64? {
        var id: UInt64?
        for await result in Transaction.all {
            if case .verified(let transaction) = result { id = max(id ?? 0, transaction.id) }
        }
        return id
    }

    private func XCTUnwrapAsync<T>(_ value: T?) async throws -> T { try XCTUnwrap(value) }

    /// StoreKit reports changes a moment later (the app hears them through
    /// Transaction.updates and refreshes then).
    private func refreshUntil(_ condition: @escaping () -> Bool) async throws {
        for _ in 0..<60 where !condition() {
            try await Task.sleep(nanoseconds: 250_000_000)
            await store.refresh()
        }
        XCTAssertTrue(condition(), "StoreKit didn't report the change within 15 seconds")
    }

    func testRestoreFindsAnEarlierPurchase() async throws {
        try await session.buyProduct(identifier: "com.cliffdao.pagechime.plus.yearly")
        XCTAssertNil(store.entitledProductID)
        await store.restore()
        XCTAssertEqual(store.entitledProductID, "com.cliffdao.pagechime.plus.yearly")
        XCTAssertEqual(service.submitted.count, 1)
    }

    func testTooManyPhonesIsShownAndTheFreePlanStillLoads() async throws {
        service.submitError = PlanError.tooManyDevices
        try await session.buyProduct(identifier: "com.cliffdao.pagechime.plus.monthly")
        try await refreshUntil { self.store.tooManyDevices }
        XCTAssertEqual(store.plan, service.plan)
        // StoreKit has it, but the server keeps the free limits on this
        // phone: what's left is shown, not "Subscribed".
        XCTAssertTrue(store.isSubscribed)
        XCTAssertFalse(store.hasPlusOnServer)
        XCTAssertEqual(store.freeScansLeft, 2)
    }
}

/// The plan's wire format and the client that fetches it.
final class PlanServiceTests: XCTestCase {
    private let baseURL = URL(string: "https://api.test")!

    override func setUp() {
        super.setUp()
        StubServer.reset()
    }

    override func tearDown() {
        StubServer.reset()
        super.tearDown()
    }

    private func service() -> BackendPlanService {
        BackendPlanService(backend: Backend(baseURL: baseURL, apiSession: StubServer.session, downloadSession: StubServer.session, sessions: StaticSessions()))
    }

    /// What the server answers (backend/src/plans.ts).
    private static let serverPlan: [String: Any] = [
        "subscribed": false,
        "subscription": NSNull(),
        "products": ["com.cliffdao.pagechime.plus.monthly", "com.cliffdao.pagechime.plus.yearly"],
        "free": [
            "provisional": true,
            "enforced": true,
            "bookScans": ["limit": 3, "used": 1, "remaining": 2, "resetsAt": "2026-12-01T00:00:00.000Z"],
            "liveReadings": ["limit": 2, "used": 0, "remaining": 2],
            "familyMembers": 2,
        ],
        "deviceCheck": "off",
    ]

    func testFetchesThePlanWithTheDeviceCheckToken() async throws {
        StubServer.routes["/v1/plan"] = { request in
            XCTAssertEqual(request.authorization, "Bearer TEST")
            XCTAssertEqual(request.body["deviceToken"] as? String, "dc-token")
            return (200, Self.serverPlan)
        }
        let plan = try await service().plan(deviceToken: "dc-token")
        XCTAssertFalse(plan.subscribed)
        XCTAssertNil(plan.subscription)
        XCTAssertEqual(plan.free.bookScans, .init(limit: 3, used: 1, remaining: 2))
        XCTAssertEqual(plan.free.liveReadings.limit, 2)
        XCTAssertEqual(plan.free.provisional, true)
    }

    func testSubmitsATransactionAndReadsTheSubscription() async throws {
        StubServer.routes["/v1/subscription"] = { request in
            XCTAssertEqual(request.body["transaction"] as? String, "a.b.c")
            XCTAssertNil(request.body["deviceToken"])
            var plan = Self.serverPlan
            plan["subscribed"] = true
            plan["subscription"] = ["productId": "com.cliffdao.pagechime.plus.yearly", "environment": "Sandbox", "expiresAt": 1_800_000_000_000, "trial": false]
            return (200, plan)
        }
        let plan = try await service().submit(transaction: "a.b.c", deviceToken: nil)
        XCTAssertTrue(plan.subscribed)
        XCTAssertEqual(plan.subscription?.productId, "com.cliffdao.pagechime.plus.yearly")
    }

    func testTooManyDevicesAndOtherErrors() async throws {
        StubServer.routes["/v1/subscription"] = { _ in (409, ["error": "in use", "code": "too_many_devices"]) }
        do {
            _ = try await service().submit(transaction: "a.b.c", deviceToken: nil)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? PlanError, .tooManyDevices)
        }
        StubServer.routes["/v1/plan"] = { _ in (503, ["error": "plans unavailable"]) }
        do {
            _ = try await service().plan(deviceToken: nil)
            XCTFail("expected an error")
        } catch BackendError.http(let status) {
            XCTAssertEqual(status, 503)
        }
    }
}

/// What live and page analysis tell the server for the free plan.
final class FreePlanRequestTests: XCTestCase {
    private let baseURL = URL(string: "https://api.test")!

    override func setUp() {
        super.setUp()
        StubServer.reset()
    }

    override func tearDown() {
        StubServer.reset()
        super.tearDown()
    }

    private func matcher() -> BackendSoundMatcher {
        BackendSoundMatcher(backend: Backend(baseURL: baseURL, apiSession: StubServer.session, downloadSession: StubServer.session, sessions: StaticSessions()))
    }

    func testLiveAnalysisSaysWhichReadingItIsFor() async throws {
        StubServer.routes["/v1/analyze"] = { _ in (200, ["sounds": []]) }
        let matcher = matcher()
        _ = try await matcher.analyze(text: "the wind blew", context: "")
        XCTAssertNil(StubServer.requests.last?.body["reading"], "Not tagged yet")

        let id = UUID()
        matcher.tagReading(id: id, mode: .noBook)
        _ = try await matcher.analyze(text: "the wind blew", context: "")
        XCTAssertEqual(StubServer.requests.last?.body["reading"] as? [String: String], ["id": id.uuidString, "mode": "noBook"])
    }

    func testFreeLimitIsToldApartFromTheDailyCap() async throws {
        StubServer.routes["/v1/analyze"] = { _ in (429, ["code": "free_limit", "limit": "liveReadings", "perDay": 2]) }
        do {
            _ = try await matcher().analyze(text: "the wind blew", context: "")
            XCTFail("expected an error")
        } catch BackendError.freeLimit(let perDay) {
            XCTAssertEqual(perDay, 2)
        }
        StubServer.routes["/v1/analyze"] = { _ in (429, ["code": "daily_limit"]) }
        do {
            _ = try await matcher().analyze(text: "the wind blew", context: "")
            XCTFail("expected an error")
        } catch BackendError.dailyLimit {}
    }

    func testPagesWithPicturesCarryTheBookAndReportASkippedPicture() async throws {
        let picture = Data([0xFF, 0xD8, 0xFF, 0xE0])
        StubServer.routes["/v1/analyze-page"] = { request in
            XCTAssertEqual(request.body["scan"] as? String, "book-1")
            return (200, ["cues": [], "pictureSkipped": true])
        }
        let skipped = expectation(forNotification: .freeScansUsedUp, object: nil)
        let page = try await matcher().analyzePage(PageAnalysisRequest(text: "The wind blew.", pageNumber: 1, picture: picture, scanID: "book-1"))
        XCTAssertTrue(page.pictureSkipped)
        await fulfillment(of: [skipped], timeout: 2)

        StubServer.routes["/v1/analyze-page"] = { request in
            XCTAssertNil(request.body["scan"], "No picture, nothing to count")
            return (200, ["cues": []])
        }
        let wordsOnly = try await matcher().analyzePage(PageAnalysisRequest(text: "The wind blew.", pageNumber: 1, scanID: "book-1"))
        XCTAssertFalse(wordsOnly.pictureSkipped)
    }
}
