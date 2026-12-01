import SwiftUI

/// How a member is called: the name they chose to show, else "家人 N".
func familyLabel(_ member: Family.Member, copy: Copy) -> String {
    member.name ?? String(localized: "Family member \(member.number)")
}

/// The "Family" row in Settings' account section.
struct FamilyRow: View {
    let copy: Copy
    @ObservedObject var account: AccountStore

    var body: some View {
        NavigationLink {
            FamilyView(copy: copy)
        } label: {
            HStack {
                Label(String(localized: "Family"), systemImage: "person.2")
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(summary).foregroundStyle(.secondary)
                    .accessibilityIdentifier("familySummary")
            }
        }
        .accessibilityIdentifier("openFamily")
    }

    private var summary: String {
        guard account.isSignedIn else { return String(localized: "Sign in first") }
        guard let family = account.family else { return String(localized: "Not set up") }
        return String(localized: "\(family.members.count) people")
    }
}

/// The family page (section 12): its members, inviting, leaving. Signed
/// out, it says what a family is and sends you to sign in first.
struct FamilyView: View {
    let copy: Copy
    @ObservedObject var account: AccountStore = .shared
    @ObservedObject var subscriptions: SubscriptionStore = .shared
    @State private var showPaywall = false
    @State private var invite: FamilyInvite?
    @State private var working = false
    @State private var failure: String?
    @State private var showName = true
    @State private var confirmingLeave = false
    @State private var removing: Family.Member?

    var body: some View {
        Form {
            if !account.isSignedIn {
                signedOut
            } else if let family = account.family {
                members(of: family)
                inviting(family)
                yourself(in: family)
            } else {
                noFamily
            }
            if let failure {
                Section {
                    Text(failure).font(.footnote).foregroundStyle(.orange)
                        .accessibilityIdentifier("familyError")
                }
                .listRowBackground(Theme.surface)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.night)
        .navigationTitle(String(localized: "Family"))
        .navigationBarTitleDisplayMode(.inline)
        .disabled(working)
        .task { await account.refreshFamily() }
        .sheet(item: $invite) { invite in
            InviteSheet(copy: copy, invite: invite)
        }
        .sheet(isPresented: $showPaywall) {
            PaywallView(copy: copy, store: subscriptions, reason: familyFailureText(FamilyError.subscriptionRequired, copy: copy))
        }
    }

    // MARK: - Not signed in / not in a family

    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "One bookshelf for the whole family"))
                .font(.headline).foregroundStyle(Theme.text)
            Text(String(localized: "A book one of you photographs appears on everyone's phone, sounds and all, with each improvement. What each phone hears while reading stays on that phone."))
            .font(.callout).foregroundStyle(Theme.muted)
        }
        .padding(.vertical, 6)
    }

    private var signedOut: some View {
        Section {
            about
            NavigationLink {
                SignInView(copy: copy)
            } label: {
                Label(String(localized: "Sign in with Apple to start"), systemImage: "apple.logo")
                    .foregroundStyle(Theme.text)
            }
            .accessibilityIdentifier("familySignIn")
        } footer: {
            Text(String(localized: "A family needs Sign in with Apple, for you and for whoever you invite."))
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private var noFamily: some View {
        Section {
            about
            nameToggle
            Button {
                run { try await account.createFamily(showingName: showName && account.account?.appleName != nil) }
            } label: {
                Label(String(localized: "Create a family"), systemImage: "plus.circle")
                    .foregroundStyle(Theme.gold)
            }
            .accessibilityIdentifier("createFamily")
            Button {
                account.pendingInvite = PendingInvite(code: nil)
            } label: {
                Label(String(localized: "Enter invite code"), systemImage: "envelope.open")
                    .foregroundStyle(Theme.text)
            }
            .accessibilityIdentifier("enterInviteCode")
        } footer: {
            Text(String(localized: "Creating a family comes with PageChime Plus, and then everyone you invite has Plus too. Joining one is free. The books on this phone go on the family's shelf, for everyone in it to see."))
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private var nameToggle: some View {
        if let name = account.account?.appleName {
            Toggle(String(localized: "Show my name (\(name))"), isOn: $showName)
                .tint(Theme.gold)
                .accessibilityIdentifier("familyShowName")
        } else {
            Text(String(localized: "Your family sees you as \"Family member\" and a number."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    // MARK: - In a family

    private func members(of family: Family) -> some View {
        Section {
            ForEach(family.members) { member in
                HStack(spacing: 12) {
                    Image(systemName: member.isOwner ? "house.fill" : "person.fill")
                        .foregroundStyle(member.isOwner ? Theme.gold : Theme.muted)
                        .frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(familyLabel(member, copy: copy)).foregroundStyle(Theme.text)
                        let tags = [member.you ? String(localized: "You") : nil, member.isOwner ? String(localized: "Created the family") : nil].compactMap { $0 }
                        if !tags.isEmpty {
                            Text(tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if family.isOwner, !member.you {
                        Button(String(localized: "Remove")) { removing = member }
                            .font(.callout)
                            .foregroundStyle(.red)
                            .buttonStyle(.borderless)
                            .accessibilityIdentifier("removeMember-\(member.number)")
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("familyMember-\(member.number)")
            }
        } header: {
            Text(String(localized: "Members"))
        } footer: {
            Text(String(localized: "Up to \(family.limit) people. Books sync with everyone's phones."))
        }
        .listRowBackground(Theme.surface)
        .confirmationDialog(
            removing.map { String(localized: "Remove \(familyLabel($0, copy: copy))?") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button(String(localized: "Remove"), role: .destructive) {
                run { try await account.removeMember(member) }
            }
            .accessibilityIdentifier("confirmRemoveMember")
        } message: { _ in
            Text(String(localized: "They stop seeing the family's shelf. The books already on their phone stay there.") + " "
                + String(localized: "They can't join a different family for 12 months."))
        }
    }

    private func inviting(_ family: Family) -> some View {
        Section {
            Button {
                run { invite = try await account.invite() }
            } label: {
                Label(String(localized: "Invite someone"), systemImage: "paperplane")
                    .foregroundStyle(family.isFull ? Theme.faint : Theme.gold)
            }
            .disabled(family.isFull)
            .accessibilityIdentifier("inviteFamily")
            if family.openInvites > 0 {
                HStack {
                    Text(String(localized: "\(family.openInvites) invites not used yet"))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button(String(localized: "Cancel them")) {
                        run { try await account.cancelInvites() }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("cancelInvites")
                }
            }
        } footer: {
            Text(family.isFull
                ? String(localized: "The family is full.")
                : String(localized: "Each invite works once, within 7 days. Send it by Messages; they sign in with Apple to join."))
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private func yourself(in family: Family) -> some View {
        Section {
            if let me = family.me {
                if me.name != nil {
                    Button(String(localized: "Hide my name")) {
                        run { try await account.showName(false) }
                    }
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("hideName")
                } else if let name = account.account?.appleName {
                    Button(String(localized: "Show my name (\(name))")) {
                        run { try await account.showName(true) }
                    }
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("showName")
                }
            }
            Button(String(localized: "Leave the family"), role: .destructive) { confirmingLeave = true }
                .accessibilityIdentifier("leaveFamily")
                .confirmationDialog(String(localized: "Leave the family?"), isPresented: $confirmingLeave, titleVisibility: .visible) {
                    Button(String(localized: "Leave"), role: .destructive) {
                        run { try await account.leaveFamily() }
                    }
                    .accessibilityIdentifier("confirmLeaveFamily")
                } message: {
                    Text(leaveMessage(family))
                }
        }
        .listRowBackground(Theme.surface)
    }

    private func leaveMessage(_ family: Family) -> String {
        let keep = String(localized: "The books on this phone stay here and sync with your own shelf again.")
        let wait = " " + String(localized: "You can't join a different family for 12 months.")
        if family.isOwner, let heir = family.heir {
            return String(localized: "The family passes to \(familyLabel(heir, copy: copy)), who joined first after you. ") + keep + wait
        }
        if family.isOwner {
            return String(localized: "You're the only one in it: the family and its shelf on the server are deleted. ") + keep
        }
        return keep + wait
    }

    private func run(_ work: @escaping () async throws -> Void) {
        working = true
        failure = nil
        Task {
            do {
                try await work()
            } catch FamilyError.subscriptionRequired {
                showPaywall = true
            } catch {
                failure = familyFailureText(error, copy: copy)
            }
            working = false
        }
    }
}

/// What deleting the account does to the family (accounts.ts deleteAccount).
func familyDeletionNote(_ family: Family, copy: Copy) -> String {
    if family.isOwner, let heir = family.heir {
        return String(localized: "The family you created passes to \(familyLabel(heir, copy: copy)), who joined first after you. The books you put on the family's shelf stay there for your family.")
    }
    if family.isOwner {
        return String(localized: "You're the only one in your family, so it's deleted too, with the books on its shelf.")
    }
    return String(localized: "You leave the family. The books you put on the family's shelf stay there for your family.")
}

func familyFailureText(_ error: Error, copy: Copy) -> String {
    switch error as? FamilyError {
    case .familyFull: return String(localized: "The family is full.")
    case .tooManyInvites: return String(localized: "Too many unused invites. Cancel them, then invite again.")
    case .inviteInvalid: return String(localized: "This invite doesn't work: it was used, cancelled or is over 7 days old. Ask for a new one.")
    case .alreadyInFamily: return String(localized: "You're already in a family. Leave it first to join another.")
    case .notOwner: return String(localized: "Only whoever created the family can do this.")
    case .notInFamily: return String(localized: "You're no longer in this family.")
    case .subscriptionRequired: return String(localized: "A family comes with PageChime Plus. Once you subscribe, everyone in it has Plus too.")
    case .switchedRecently: return String(localized: "You left a family less than a year ago, so you can't join a different one yet. You can go back to the family you left, or subscribe and create your own.")
    case nil: return String(localized: "That didn't work. Check the internet connection and try again.")
    }
}

/// The invite just made: the code, the link, and sending it.
struct InviteSheet: View {
    let copy: Copy
    let invite: FamilyInvite
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        String(localized: "Let's share our PageChime bookshelf. Open \(invite.link.absoluteString) or enter the code \(invite.code) in PageChime → Settings → Family (works once, within 7 days).")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Text(String(localized: "Invite code"))
                    .font(.headline).foregroundStyle(Theme.muted)
                Text(invite.code)
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("inviteCode")
                Text(String(localized: "Works once, within 7 days. They need PageChime and Sign in with Apple."))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: message) {
                    Label(String(localized: "Send the invite"), systemImage: "square.and.arrow.up")
                        .fontWeight(.semibold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.gold, in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(Theme.onGold)
                }
                .accessibilityIdentifier("shareInvite")
                Spacer()
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.night)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) { dismiss() }
                        .accessibilityIdentifier("inviteDone")
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
    }
}

/// Joining a family: from an invite link, or with a code typed in.
struct JoinFamilyView: View {
    let copy: Copy
    let invite: PendingInvite
    @ObservedObject var account: AccountStore = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var preview: InvitePreview?
    @State private var showName = true
    @State private var working = false
    @State private var failure: String?

    private var normalized: String? { FamilyInviteCode.normalize(code) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(String(localized: "Join a family"))
                        .font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("joinFamilyTitle")
                    if let preview {
                        Text(previewText(preview)).foregroundStyle(Theme.text)
                            .accessibilityIdentifier("invitePreview")
                    }
                    TextField(String(localized: "Invite code, e.g. K7MX-4QPA"), text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .accessibilityIdentifier("inviteCodeField")
                } footer: {
                    Text(String(localized: "The family shares one bookshelf. The books on this phone go on it too. What this phone hears while reading stays here."))
                }
                .listRowBackground(Theme.surface)

                if account.family != nil {
                    Section {
                        Text(String(localized: "You're already in a family. Leave it in Settings → Family to join this one."))
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(Theme.surface)
                } else if !account.isSignedIn {
                    Section {
                        NavigationLink {
                            SignInView(copy: copy)
                        } label: {
                            Label(String(localized: "Sign in with Apple to join"), systemImage: "apple.logo")
                                .foregroundStyle(Theme.text)
                        }
                        .accessibilityIdentifier("joinSignIn")
                    } footer: {
                        Text(String(localized: "Joining a family needs Sign in with Apple."))
                    }
                    .listRowBackground(Theme.surface)
                } else {
                    Section {
                        if let name = account.account?.appleName {
                            Toggle(String(localized: "Show my name (\(name))"), isOn: $showName)
                                .tint(Theme.gold)
                        }
                        Button {
                            join()
                        } label: {
                            HStack {
                                if working { ProgressView() }
                                Text(String(localized: "Join")).fontWeight(.semibold)
                            }
                            .foregroundStyle(normalized == nil ? Theme.faint : Theme.gold)
                        }
                        .disabled(normalized == nil || working)
                        .accessibilityIdentifier("joinFamily")
                    } footer: {
                        Text(String(localized: "If you leave a family later, you can't join a different one for 12 months."))
                    }
                    .listRowBackground(Theme.surface)
                }

                if let failure {
                    Section {
                        Text(failure).font(.footnote).foregroundStyle(.orange)
                            .accessibilityIdentifier("joinError")
                    }
                    .listRowBackground(Theme.surface)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.night)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(String(localized: "Cancel")) { dismiss() }
                        .disabled(working)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { if code.isEmpty, let given = invite.code { code = given } }
        .task(id: normalized) { await loadPreview() }
    }

    private func previewText(_ preview: InvitePreview) -> String {
        if let inviter = preview.inviter {
            return String(localized: "\(inviter) invited you. The family has \(preview.members) people.")
        }
        return String(localized: "You're invited to a family of \(preview.members).")
    }

    private func loadPreview() async {
        preview = nil
        guard let normalized else { return }
        do {
            preview = try await account.previewInvite(normalized)
            failure = nil
        } catch {
            if error is FamilyError { failure = familyFailureText(error, copy: copy) }
        }
    }

    private func join() {
        guard let normalized else { return }
        working = true
        failure = nil
        Task {
            do {
                try await account.joinFamily(code: normalized, showingName: showName && account.account?.appleName != nil)
                dismiss()
            } catch {
                failure = familyFailureText(error, copy: copy)
            }
            working = false
        }
    }
}

extension View {
    /// Shows the join sheet for an invite: a link (pagechime://join/<code>)
    /// or "enter invite code". The app's root view handles links and presents
    /// the sheet unless another sheet (Settings) is up; that sheet then
    /// presents it with `handlesLinks: false`.
    func familyInvites(copy: Copy, handlesLinks: Bool = true, presents: Bool = true) -> some View {
        modifier(FamilyInviteHandler(copy: copy, handlesLinks: handlesLinks, presents: presents))
    }
}

private struct FamilyInviteHandler: ViewModifier {
    let copy: Copy
    let handlesLinks: Bool
    let presents: Bool
    @ObservedObject var account: AccountStore = .shared

    func body(content: Content) -> some View {
        content
            .onOpenURL { url in
                if handlesLinks { account.open(url) }
            }
            .sheet(item: presents ? $account.pendingInvite : .constant(nil)) { invite in
                JoinFamilyView(copy: copy, invite: invite, account: account)
            }
    }
}
