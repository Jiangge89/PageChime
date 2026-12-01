import Foundation

/// A family: parents who share one bookshelf (backend/src/families.ts). An
/// account is in at most one. While it is, this phone syncs the family's
/// shelf instead of the account's own; reading records stay on the phone.
struct Family: Codable, Equatable {
    struct Member: Codable, Equatable, Identifiable {
        let id: String
        /// The name they chose to show the family; nil shows "家人 <number>".
        let name: String?
        /// 1 for whoever joined first.
        let number: Int
        let role: String
        let you: Bool

        var isOwner: Bool { role == "owner" }
    }

    /// The family's shelf.
    let id: String
    let role: String
    let members: [Member]
    let openInvites: Int
    /// How many people the family may have.
    let limit: Int

    var isOwner: Bool { role == "owner" }
    var me: Member? { members.first(where: \.you) }
    var isFull: Bool { members.count >= limit }

    /// Who the family passes to if the owner leaves: whoever joined first after them.
    var heir: Member? { members.filter { !$0.you }.min { $0.number < $1.number } }
}

struct FamilyInvite: Equatable, Identifiable {
    /// "ABCD-EFGH".
    let code: String
    let link: URL
    let expiresAt: Date?

    var id: String { code }
}

struct InvitePreview: Equatable {
    /// The inviter's name, if they show it.
    let inviter: String?
    let members: Int
}

/// What the server can refuse, by its `code` (FamilyError in families.ts).
enum FamilyError: String, Error {
    case alreadyInFamily = "already_in_family"
    case notInFamily = "not_in_family"
    case notOwner = "not_owner"
    case familyFull = "family_full"
    case tooManyInvites = "too_many_invites"
    case inviteInvalid = "invite_invalid"
    /// Creating a family and inviting need PageChime Plus in the family (402).
    case subscriptionRequired = "subscription_required"
    /// Left another family less than 12 months ago (families.ts FAMILY_SWITCH_DAYS).
    case switchedRecently = "switched_recently"
}

/// What happened when someone left (LeaveOutcome in families.ts).
enum FamilyLeaveOutcome: String {
    case left
    case handedOver
    case dissolved
}

/// The family endpoints (backend/src/familyRoutes.ts).
protocol FamilyAPI {
    func family() async throws -> Family?
    func createFamily(name: String?) async throws -> Family?
    func invite() async throws -> FamilyInvite
    func cancelInvites() async throws
    func previewInvite(_ code: String) async throws -> InvitePreview
    func joinFamily(code: String, name: String?) async throws -> Family?
    func leaveFamily() async throws -> FamilyLeaveOutcome
    func removeMember(_ id: String) async throws -> Family?
    func setFamilyName(_ name: String?) async throws -> Family?
}

enum FamilyInviteCode {
    private static let alphabet = Set("ABCDEFGHJKMNPQRSTUVWXYZ23456789")

    /// What was typed or tapped → "ABCD-EFGH", or nil if it can't be a code.
    static func normalize(_ text: String) -> String? {
        let code = text.uppercased().filter { !$0.isWhitespace && $0 != "-" }
        guard code.count == 8, code.allSatisfy(alphabet.contains) else { return nil }
        return "\(code.prefix(4))-\(code.suffix(4))"
    }

    /// The code in an invite link: pagechime://join/<code>, or
    /// https://<server>/join/<code> (if universal links are set up).
    static func from(_ url: URL) -> String? {
        if url.scheme?.lowercased() == "pagechime" {
            guard url.host?.lowercased() == "join" else { return nil }
            return url.pathComponents.dropFirst().first.flatMap(normalize)
        }
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "join"), index + 1 < parts.count else { return nil }
        return normalize(parts[index + 1])
    }
}

extension Family {
    static func decode(_ value: Any?) throws -> Family? {
        guard let value, !(value is NSNull) else { return nil }
        let data = try JSONSerialization.data(withJSONObject: value)
        return try JSONDecoder().decode(Family.self, from: data)
    }
}

extension BackendAccountAPI: FamilyAPI {
    func family() async throws -> Family? {
        try Family.decode(try await call("GET", "/v1/family")["family"])
    }

    func createFamily(name: String?) async throws -> Family? {
        try Family.decode(try await call("POST", "/v1/family", json: ["name": nullable(name)])["family"])
    }

    func invite() async throws -> FamilyInvite {
        let body = try await call("POST", "/v1/family/invites")
        guard let code = body["code"] as? String, let link = (body["link"] as? String).flatMap(URL.init(string:)) else {
            throw AccountError.invalidResponse
        }
        let expires = (body["expiresAt"] as? String).flatMap { Self.parseDate($0) }
        return FamilyInvite(code: code, link: link, expiresAt: expires)
    }

    func cancelInvites() async throws {
        _ = try await call("DELETE", "/v1/family/invites")
    }

    func previewInvite(_ code: String) async throws -> InvitePreview {
        let body = try await call("GET", "/v1/family/invites/\(code)")
        return InvitePreview(inviter: body["inviter"] as? String, members: body["members"] as? Int ?? 0)
    }

    func joinFamily(code: String, name: String?) async throws -> Family? {
        try Family.decode(try await call("POST", "/v1/family/join", json: ["code": code, "name": nullable(name)])["family"])
    }

    func leaveFamily() async throws -> FamilyLeaveOutcome {
        let body = try await call("POST", "/v1/family/leave")
        return (body["outcome"] as? String).flatMap(FamilyLeaveOutcome.init(rawValue:)) ?? .left
    }

    func removeMember(_ id: String) async throws -> Family? {
        try Family.decode(try await call("DELETE", "/v1/family/members/\(id)")["family"])
    }

    func setFamilyName(_ name: String?) async throws -> Family? {
        try Family.decode(try await call("POST", "/v1/family/name", json: ["name": nullable(name)])["family"])
    }

    static func parseDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text) ?? ISO8601DateFormatter().date(from: text)
    }
}

// MARK: - The family, for the screens

extension AccountStore {
    /// Creates a family with this account as its owner; this phone's books go on its shelf.
    func createFamily(showingName: Bool) async throws {
        guard let familyAPI else { throw BackendError.notConfigured }
        applyFamily(try await familyAPI.createFamily(name: showingName ? account?.appleName : nil))
        await syncNow()
    }

    func invite() async throws -> FamilyInvite {
        guard let familyAPI else { throw BackendError.notConfigured }
        let invite = try await familyAPI.invite()
        await refreshFamily()
        return invite
    }

    func cancelInvites() async throws {
        guard let familyAPI else { throw BackendError.notConfigured }
        try await familyAPI.cancelInvites()
        await refreshFamily()
    }

    func previewInvite(_ code: String) async throws -> InvitePreview {
        guard let familyAPI else { throw BackendError.notConfigured }
        return try await familyAPI.previewInvite(code)
    }

    /// Joins the invite's family; this phone's books go on its shelf.
    func joinFamily(code: String, showingName: Bool) async throws {
        guard let familyAPI else { throw BackendError.notConfigured }
        applyFamily(try await familyAPI.joinFamily(code: code, name: showingName ? account?.appleName : nil))
        await syncNow()
    }

    /// Leaves the family. The books on this phone stay and sync with the
    /// account's own shelf again.
    @discardableResult
    func leaveFamily() async throws -> FamilyLeaveOutcome {
        guard let familyAPI else { throw BackendError.notConfigured }
        let outcome: FamilyLeaveOutcome
        do {
            outcome = try await familyAPI.leaveFamily()
        } catch FamilyError.notInFamily {
            outcome = .left
        }
        applyFamily(nil)
        await syncNow()
        return outcome
    }

    func removeMember(_ member: Family.Member) async throws {
        guard let familyAPI else { throw BackendError.notConfigured }
        applyFamily(try await familyAPI.removeMember(member.id))
    }

    /// Shows the name Apple gave at sign-in to the family, or hides it.
    func showName(_ show: Bool) async throws {
        guard let familyAPI else { throw BackendError.notConfigured }
        applyFamily(try await familyAPI.setFamilyName(show ? account?.appleName : nil))
    }
}

#if DEBUG
/// The family server, faked for UI tests: one family in memory.
extension UITestAccountAPI: FamilyAPI {
    func family() async throws -> Family? { fakeFamily }

    func createFamily(name: String?) async throws -> Family? {
        if withoutPlus { throw FamilyError.subscriptionRequired }
        fakeFamily = Family(
            id: "shelf_uitestfamily00000",
            role: "owner",
            members: [Family.Member(id: "mbr_uitest_me_000000", name: name, number: 1, role: "owner", you: true)],
            openInvites: 0,
            limit: 6
        )
        return fakeFamily
    }

    func invite() async throws -> FamilyInvite {
        if withoutPlus { throw FamilyError.subscriptionRequired }
        if let family = fakeFamily {
            fakeFamily = Family(id: family.id, role: family.role, members: family.members, openInvites: family.openInvites + 1, limit: family.limit)
        }
        return FamilyInvite(code: "K7MX-4QPA", link: URL(string: "https://pagechime.test/join/K7MX-4QPA")!, expiresAt: Date().addingTimeInterval(7 * 86400))
    }

    func cancelInvites() async throws {
        if let family = fakeFamily {
            fakeFamily = Family(id: family.id, role: family.role, members: family.members, openInvites: 0, limit: family.limit)
        }
    }

    func previewInvite(_: String) async throws -> InvitePreview { InvitePreview(inviter: nil, members: 2) }

    func joinFamily(code _: String, name: String?) async throws -> Family? {
        fakeFamily = Family(
            id: "shelf_uitestfamily00000",
            role: "member",
            members: [
                Family.Member(id: "mbr_uitest_owner_0000", name: nil, number: 1, role: "owner", you: false),
                Family.Member(id: "mbr_uitest_me_000000", name: name, number: 2, role: "member", you: true),
            ],
            openInvites: 0,
            limit: 6
        )
        return fakeFamily
    }

    func leaveFamily() async throws -> FamilyLeaveOutcome {
        defer { fakeFamily = nil }
        return fakeFamily?.isOwner == true && (fakeFamily?.members.count ?? 0) == 1 ? .dissolved : .left
    }

    func removeMember(_ id: String) async throws -> Family? {
        guard let family = fakeFamily else { throw FamilyError.notInFamily }
        fakeFamily = Family(id: family.id, role: family.role, members: family.members.filter { $0.id != id },
                            openInvites: family.openInvites, limit: family.limit)
        return fakeFamily
    }

    func setFamilyName(_ name: String?) async throws -> Family? {
        guard let family = fakeFamily else { throw FamilyError.notInFamily }
        fakeFamily = Family(id: family.id, role: family.role, members: family.members.map {
            $0.you ? Family.Member(id: $0.id, name: name, number: $0.number, role: $0.role, you: true) : $0
        }, openInvites: family.openInvites, limit: family.limit)
        return fakeFamily
    }
}
#endif

/// An invite opened in the app (a link, or "enter invite code" with no code yet).
struct PendingInvite: Identifiable, Equatable {
    let code: String?

    var id: String { code ?? "typed" }
}

extension AccountStore {
    /// An invite link opened the app: show the join sheet. False if the URL isn't one.
    @discardableResult
    func open(_ url: URL) -> Bool {
        guard let code = FamilyInviteCode.from(url) else { return false }
        pendingInvite = PendingInvite(code: code)
        return true
    }
}

/// A JSON value that's null when there's nothing.
private func nullable(_ value: String?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}
