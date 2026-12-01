import DeviceCheck
import Foundation
import StoreKit

/// What the server says this phone may use (`POST /v1/plan`). The free
/// numbers come from the server's config, so they change without an update.
struct PlanStatus: Codable, Equatable {
    struct Allowance: Codable, Equatable {
        let limit: Int
        let used: Int
        let remaining: Int
    }

    struct Free: Codable, Equatable {
        /// The numbers aren't final yet.
        var provisional: Bool?
        /// False when the server has the limits switched off.
        var enforced: Bool?
        let bookScans: Allowance
        let liveReadings: Allowance
        /// Improvements that aren't shared (sharing off, or no barcode).
        var privateImprovements: PrivateImprovements?
    }

    struct PrivateImprovements: Codable, Equatable {
        let perBook: Int
        let perMonth: Int
    }

    struct Subscription: Codable, Equatable {
        let productId: String
        /// Milliseconds since 1970.
        let expiresAt: Double
        var trial: Bool?
    }

    let subscribed: Bool
    var subscription: Subscription?
    /// "family": someone else in the family subscribes; "own": this phone's Apple ID.
    var through: String?
    var products: [String]?
    let free: Free
}

enum PlanError: Error, Equatable {
    /// The subscription is already used on as many phones as it allows.
    case tooManyDevices
}

/// The server side of the plan, so tests can stand in for it.
protocol PlanServing {
    func plan(deviceToken: String?) async throws -> PlanStatus
    /// A StoreKit transaction (its JWS) for the server to verify; returns the plan after it.
    func submit(transaction jws: String, deviceToken: String?) async throws -> PlanStatus
}

final class BackendPlanService: PlanServing {
    private let backend: Backend?

    init(backend: Backend? = .shared) {
        self.backend = backend
    }

    func plan(deviceToken: String?) async throws -> PlanStatus {
        var body: [String: Any] = [:]
        if let deviceToken { body["deviceToken"] = deviceToken }
        return try await post("/v1/plan", body)
    }

    func submit(transaction jws: String, deviceToken: String?) async throws -> PlanStatus {
        var body: [String: Any] = ["transaction": jws]
        if let deviceToken { body["deviceToken"] = deviceToken }
        return try await post("/v1/subscription", body)
    }

    private func post(_ path: String, _ body: [String: Any]) async throws -> PlanStatus {
        guard let backend else { throw BackendError.notConfigured }
        let (status, json) = try await backend.authorized { token in
            try await backend.pages.post(path, body: body, bearer: token)
        }
        if status == 409, json["code"] as? String == "too_many_devices" { throw PlanError.tooManyDevices }
        guard status == 200 else { throw BackendError.http(status) }
        let data = try JSONSerialization.data(withJSONObject: json)
        return try JSONDecoder().decode(PlanStatus.self, from: data)
    }
}

/// Apple's DeviceCheck token, so the server can remember "this month's free
/// scans are used up" across a reinstall. Nil where unsupported (simulator).
protocol DeviceTokenProviding {
    func token() async -> String?
}

struct AppleDeviceToken: DeviceTokenProviding {
    func token() async -> String? {
        guard DCDevice.current.isSupported else { return nil }
        return try? await DCDevice.current.generateToken().base64EncodedString()
    }
}

/// The subscription (StoreKit 2, with the App Store's free trial) and the
/// free allowance. StoreKit decides what this phone has bought; the server
/// decides what that allows, after checking the purchase itself.
@MainActor
final class SubscriptionStore: ObservableObject {
    static let shared = SubscriptionStore()

    /// The subscription group's products (also in PageChime.storekit and App
    /// Store Connect). The server's SUBSCRIPTION_PRODUCT_IDS must match.
    nonisolated static let productIDs = ["com.cliffdao.pagechime.plus.monthly", "com.cliffdao.pagechime.plus.yearly"]

    /// The free numbers until the server has answered (the design doc's suggestions).
    static let defaultFreeScansPerMonth = 3
    static let defaultFreeReadingsPerDay = 2
    static let defaultFreeImprovementsPerBook = 2
    static let defaultFreeImprovementsPerMonth = 5

    @Published private(set) var products: [Product] = []
    @Published private(set) var plan: PlanStatus?
    /// StoreKit on this phone has an active subscription now.
    @Published private(set) var entitledProductID: String?
    @Published private(set) var isInTrial = false
    @Published private(set) var renewsOrEnds: Date?
    @Published private(set) var isEligibleForTrial = true
    /// The subscription is used on too many phones for the server to add this one.
    @Published private(set) var tooManyDevices = false
    /// Products couldn't be loaded (offline, or the App Store unavailable).
    @Published private(set) var productsUnavailable = false

    private let service: PlanServing
    private let deviceToken: DeviceTokenProviding
    private let productIDs: [String]
    private var updates: Task<Void, Never>?
    /// The last transaction the server accepted, so it isn't sent again and again.
    private var submitted: (id: UInt64, signed: Date)?

    init(
        service: PlanServing = BackendPlanService(),
        deviceToken: DeviceTokenProviding = AppleDeviceToken(),
        productIDs: [String] = SubscriptionStore.productIDs
    ) {
        self.service = service
        self.deviceToken = deviceToken
        self.productIDs = productIDs
    }

    deinit { updates?.cancel() }

    // MARK: - What the app shows

    var isSubscribed: Bool { entitledProductID != nil || plan?.subscribed == true }
    /// Plus because someone else in the family subscribes (nothing to manage here).
    var isSubscribedThroughFamily: Bool { entitledProductID == nil && plan?.subscribed == true && plan?.through == "family" }

    /// Whether the server lifts the free limits on this phone: what limits
    /// apply follows it, not StoreKit alone (it may refuse a subscription
    /// used on too many phones). Until it has answered, StoreKit's word.
    var hasPlusOnServer: Bool { plan.map(\.subscribed) ?? (entitledProductID != nil) }

    /// Free whole-book scans left this month; nil when subscribed or not known yet.
    var freeScansLeft: Int? {
        guard !hasPlusOnServer, let free = plan?.free, free.enforced != false else { return nil }
        return free.bookScans.remaining
    }

    var freeScansPerMonth: Int { plan?.free.bookScans.limit ?? Self.defaultFreeScansPerMonth }
    var freeReadingsPerDay: Int { plan?.free.liveReadings.limit ?? Self.defaultFreeReadingsPerDay }
    var freeImprovementsPerBook: Int { plan?.free.privateImprovements?.perBook ?? Self.defaultFreeImprovementsPerBook }
    var freeImprovementsPerMonth: Int { plan?.free.privateImprovements?.perMonth ?? Self.defaultFreeImprovementsPerMonth }

    /// Show "used up" before the camera. Never when the server hasn't said
    /// so: being offline mustn't stop anyone photographing a book.
    var freeScansUsedUp: Bool { freeScansLeft == 0 }

    // MARK: - Updating

    /// Once at launch: follows purchases made anywhere (renewals, Ask to
    /// Buy, another device), then loads everything.
    func start() {
        guard updates == nil else { return }
        updates = Task { [weak self] in
            for await update in Transaction.updates {
                guard let self else { return }
                if case .verified(let transaction) = update { await transaction.finish() }
                await self.refresh()
            }
        }
        NotificationCenter.default.addObserver(forName: .freeScansUsedUp, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.noteFreeScansUsedUp() }
        }
        Task {
            await loadProducts()
            await refresh()
        }
    }

    func loadProducts() async {
        do {
            let loaded = try await Product.products(for: productIDs)
            products = loaded.sorted { $0.price < $1.price }
            productsUnavailable = loaded.isEmpty
        } catch {
            productsUnavailable = true
        }
        if let first = products.first?.subscription {
            isEligibleForTrial = await first.isEligibleForIntroOffer
        }
    }

    /// What StoreKit has, then what the server allows.
    func refresh() async {
        let entitlement = await currentEntitlement()
        entitledProductID = entitlement?.transaction.productID
        isInTrial = entitlement.map { Self.isIntroductory($0.transaction) } ?? false
        renewsOrEnds = entitlement?.transaction.expirationDate
        let token = await deviceToken.token()
        do {
            if let entitlement, submitted?.id != entitlement.transaction.id || submitted?.signed != entitlement.transaction.signedDate {
                plan = try await service.submit(transaction: entitlement.jws, deviceToken: token)
                submitted = (entitlement.transaction.id, entitlement.transaction.signedDate)
                tooManyDevices = false
            } else {
                plan = try await service.plan(deviceToken: token)
            }
        } catch PlanError.tooManyDevices {
            tooManyDevices = true
            plan = try? await service.plan(deviceToken: token)
        } catch {
            // Offline or no server: keep what was known.
        }
    }

    /// Buys `product` (the trial if eligible). True once it's bought.
    @discardableResult
    func purchase(_ product: Product) async throws -> Bool {
        switch try await product.purchase() {
        case .success(let result):
            guard case .verified(let transaction) = result else { return false }
            await transaction.finish()
            await refresh()
            return true
        case .pending, .userCancelled:
            return false
        @unknown default:
            return false
        }
    }

    /// "Restore purchases": asks the App Store for this Apple ID's purchases.
    func restore() async {
        try? await AppStore.sync()
        await refresh()
    }

    /// Called when the server analyzed a book's pages without their pictures.
    func noteFreeScansUsedUp() {
        Task { await refresh() }
    }

    private static func isIntroductory(_ transaction: Transaction) -> Bool {
        if #available(iOS 17.2, *) { return transaction.offer?.type == .introductory }
        return transaction.offerType == .introductory
    }

    private func currentEntitlement() async -> (transaction: Transaction, jws: String)? {
        var best: (transaction: Transaction, jws: String)?
        for await result in Transaction.currentEntitlements {
            guard case .verified(let transaction) = result, productIDs.contains(transaction.productID),
                  transaction.revocationDate == nil,
                  (transaction.expirationDate ?? .distantFuture) > Date()
            else { continue }
            // Ended early (expired in billing, refunded) before its expiry date.
            if let status = await transaction.subscriptionStatus, status.state == .expired || status.state == .revoked { continue }
            if best == nil || (transaction.expirationDate ?? .distantFuture) > (best!.transaction.expirationDate ?? .distantFuture) {
                best = (transaction, result.jwsRepresentation)
            }
        }
        return best
    }
}
