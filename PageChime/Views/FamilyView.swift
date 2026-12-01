import SwiftUI

/// How a member is called: the name they chose to show, else "家人 N".
func familyLabel(_ member: Family.Member, copy: Copy) -> String {
    member.name ?? copy("Family member \(member.number)", "家人 \(member.number)")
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
                Label(copy("Family", "家庭"), systemImage: "person.2")
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(summary).foregroundStyle(.secondary)
                    .accessibilityIdentifier("familySummary")
            }
        }
        .accessibilityIdentifier("openFamily")
    }

    private var summary: String {
        guard account.isSignedIn else { return copy("Sign in first", "先登录") }
        guard let family = account.family else { return copy("Not set up", "未加入") }
        return copy("\(family.members.count) people", "\(family.members.count) 人")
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
        .navigationTitle(copy("Family", "家庭"))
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
            Text(copy("One bookshelf for the whole family", "全家共用一个书架"))
                .font(.headline).foregroundStyle(Theme.text)
            Text(copy(
                "A book one of you photographs appears on everyone's phone, sounds and all, with each improvement. What each phone hears while reading stays on that phone.",
                "谁拍的书，全家的手机上都有，音效方案和每次改进也一起共享。读书时听到的文字仍只留在各自的手机上。"
            ))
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
                Label(copy("Sign in with Apple to start", "先通过 Apple 登录"), systemImage: "apple.logo")
                    .foregroundStyle(Theme.text)
            }
            .accessibilityIdentifier("familySignIn")
        } footer: {
            Text(copy("A family needs Sign in with Apple, for you and for whoever you invite.",
                      "建家庭和加入家庭都要先通过 Apple 登录。"))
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
                Label(copy("Create a family", "创建家庭"), systemImage: "plus.circle")
                    .foregroundStyle(Theme.gold)
            }
            .accessibilityIdentifier("createFamily")
            Button {
                account.pendingInvite = PendingInvite(code: nil)
            } label: {
                Label(copy("Enter invite code", "输入邀请码"), systemImage: "envelope.open")
                    .foregroundStyle(Theme.text)
            }
            .accessibilityIdentifier("enterInviteCode")
        } footer: {
            Text(copy(
                "Creating a family comes with PageChime Plus, and then everyone you invite has Plus too. Joining one is free. The books on this phone go on the family's shelf, for everyone in it to see.",
                "创建家庭需要订阅；订阅后，你邀请的每个人也都能用全部功能。加入别人的家庭不用订阅。这台手机上的书也会放进家庭书架，家人都能看到。"
            ))
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private var nameToggle: some View {
        if let name = account.account?.appleName {
            Toggle(copy("Show my name (\(name))", "让家人看到我的名字（\(name)）"), isOn: $showName)
                .tint(Theme.gold)
                .accessibilityIdentifier("familyShowName")
        } else {
            Text(copy("Your family sees you as \"Family member\" and a number.", "家人会看到你是「家人」加一个编号。"))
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
                        let tags = [member.you ? copy("You", "我") : nil, member.isOwner ? copy("Created the family", "创建者") : nil].compactMap { $0 }
                        if !tags.isEmpty {
                            Text(tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if family.isOwner, !member.you {
                        Button(copy("Remove", "移出")) { removing = member }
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
            Text(copy("Members", "成员"))
        } footer: {
            Text(copy("Up to \(family.limit) people. Books sync with everyone's phones.",
                      "最多 \(family.limit) 人。书架在每个人的手机上同步。"))
        }
        .listRowBackground(Theme.surface)
        .confirmationDialog(
            removing.map { copy("Remove \(familyLabel($0, copy: copy))?", "把「\(familyLabel($0, copy: copy))」移出家庭？") } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { member in
            Button(copy("Remove", "移出"), role: .destructive) {
                run { try await account.removeMember(member) }
            }
            .accessibilityIdentifier("confirmRemoveMember")
        } message: { _ in
            Text(copy(
                "They stop seeing the family's shelf. The books already on their phone stay there.",
                "对方以后看不到家庭书架，不再同步。已经在对方手机上的书会留在那里。"
            ))
        }
    }

    private func inviting(_ family: Family) -> some View {
        Section {
            Button {
                run { invite = try await account.invite() }
            } label: {
                Label(copy("Invite someone", "邀请家人"), systemImage: "paperplane")
                    .foregroundStyle(family.isFull ? Theme.faint : Theme.gold)
            }
            .disabled(family.isFull)
            .accessibilityIdentifier("inviteFamily")
            if family.openInvites > 0 {
                HStack {
                    Text(copy("\(family.openInvites) invites not used yet", "\(family.openInvites) 个邀请还没被使用"))
                        .foregroundStyle(Theme.text)
                    Spacer()
                    Button(copy("Cancel them", "全部作废")) {
                        run { try await account.cancelInvites() }
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("cancelInvites")
                }
            }
        } footer: {
            Text(family.isFull
                ? copy("The family is full.", "家庭已满。")
                : copy("Each invite works once, within 7 days. Send it by Messages; they sign in with Apple to join.",
                       "每个邀请只能用一次，7 天内有效。可以用信息发给对方，对方通过 Apple 登录后加入。"))
        }
        .listRowBackground(Theme.surface)
    }

    @ViewBuilder private func yourself(in family: Family) -> some View {
        Section {
            if let me = family.me {
                if me.name != nil {
                    Button(copy("Hide my name", "不显示我的名字")) {
                        run { try await account.showName(false) }
                    }
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("hideName")
                } else if let name = account.account?.appleName {
                    Button(copy("Show my name (\(name))", "显示我的名字（\(name)）")) {
                        run { try await account.showName(true) }
                    }
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("showName")
                }
            }
            Button(copy("Leave the family", "离开家庭"), role: .destructive) { confirmingLeave = true }
                .accessibilityIdentifier("leaveFamily")
                .confirmationDialog(copy("Leave the family?", "离开家庭？"), isPresented: $confirmingLeave, titleVisibility: .visible) {
                    Button(copy("Leave", "离开"), role: .destructive) {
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
        let keep = copy("The books on this phone stay here and sync with your own shelf again.",
                        "这台手机上的书会留在手机上，以后和你自己的书架同步。")
        if family.isOwner, let heir = family.heir {
            return copy("The family passes to \(familyLabel(heir, copy: copy)), who joined first after you. ",
                        "家庭会交给「\(familyLabel(heir, copy: copy))」（在你之后最早加入的人）。") + keep
        }
        if family.isOwner {
            return copy("You're the only one in it: the family and its shelf on the server are deleted. ",
                        "家庭里只有你一个人：家庭和服务器上的家庭书架会被删除。") + keep
        }
        return keep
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
        return copy("The family you created passes to \(familyLabel(heir, copy: copy)), who joined first after you. The books you put on the family's shelf stay there for your family.",
                    "你创建的家庭会交给「\(familyLabel(heir, copy: copy))」（在你之后最早加入的人）。你放进家庭书架的书会留给家人。")
    }
    if family.isOwner {
        return copy("You're the only one in your family, so it's deleted too, with the books on its shelf.",
                    "家庭里只有你一个人，所以家庭和家庭书架上的书也会一起删除。")
    }
    return copy("You leave the family. The books you put on the family's shelf stay there for your family.",
                "你会离开家庭。你放进家庭书架的书会留给家人。")
}

func familyFailureText(_ error: Error, copy: Copy) -> String {
    switch error as? FamilyError {
    case .familyFull: return copy("The family is full.", "这个家庭已经满了。")
    case .tooManyInvites: return copy("Too many unused invites. Cancel them, then invite again.", "没用掉的邀请太多了。先把它们作废，再重新邀请。")
    case .inviteInvalid: return copy("This invite doesn't work: it was used, cancelled or is over 7 days old. Ask for a new one.",
                                     "这个邀请用不了：可能已经用过、被作废或超过 7 天。请让家人重新邀请。")
    case .alreadyInFamily: return copy("You're already in a family. Leave it first to join another.", "你已经在一个家庭里了。先离开它，才能加入别的家庭。")
    case .notOwner: return copy("Only whoever created the family can do this.", "只有创建家庭的人可以这样做。")
    case .notInFamily: return copy("You're no longer in this family.", "你已经不在这个家庭里了。")
    case .subscriptionRequired: return copy("A family comes with PageChime Plus. Once you subscribe, everyone in it has Plus too.",
                                            "家庭是订阅的一部分。订阅后，家里每个人都能用全部功能。")
    case nil: return copy("That didn't work. Check the internet connection and try again.", "没有成功，请检查网络后再试。")
    }
}

/// The invite just made: the code, the link, and sending it.
struct InviteSheet: View {
    let copy: Copy
    let invite: FamilyInvite
    @Environment(\.dismiss) private var dismiss

    private var message: String {
        copy("Let's share our PageChime bookshelf. Open \(invite.link.absoluteString) or enter the code \(invite.code) in PageChime → Settings → Family (works once, within 7 days).",
             "来 PageChime 和我共用书架吧。打开 \(invite.link.absoluteString) ，或在 PageChime 的 设置 → 家庭 里输入邀请码 \(invite.code)（7 天内有效，只能用一次）。")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 22) {
                Text(copy("Invite code", "邀请码"))
                    .font(.headline).foregroundStyle(Theme.muted)
                Text(invite.code)
                    .font(.system(size: 36, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("inviteCode")
                Text(copy("Works once, within 7 days. They need PageChime and Sign in with Apple.",
                          "只能用一次，7 天内有效。对方要先装 PageChime，并通过 Apple 登录。"))
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                ShareLink(item: message) {
                    Label(copy("Send the invite", "发送邀请"), systemImage: "square.and.arrow.up")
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
                    Button(copy("Done", "完成")) { dismiss() }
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
                    Text(copy("Join a family", "加入家庭"))
                        .font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                        .accessibilityIdentifier("joinFamilyTitle")
                    if let preview {
                        Text(previewText(preview)).foregroundStyle(Theme.text)
                            .accessibilityIdentifier("invitePreview")
                    }
                    TextField(copy("Invite code, e.g. K7MX-4QPA", "邀请码，例如 K7MX-4QPA"), text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .font(.system(.body, design: .monospaced))
                        .accessibilityIdentifier("inviteCodeField")
                } footer: {
                    Text(copy("The family shares one bookshelf. The books on this phone go on it too. What this phone hears while reading stays here.",
                              "家庭共用一个书架，这台手机上的书也会放进去。读书时听到的文字仍只留在这台手机上。"))
                }
                .listRowBackground(Theme.surface)

                if account.family != nil {
                    Section {
                        Text(copy("You're already in a family. Leave it in Settings → Family to join this one.",
                                  "你已经在一个家庭里了。要加入这个家庭，先在 设置 → 家庭 里离开现在的家庭。"))
                            .foregroundStyle(.orange)
                    }
                    .listRowBackground(Theme.surface)
                } else if !account.isSignedIn {
                    Section {
                        NavigationLink {
                            SignInView(copy: copy)
                        } label: {
                            Label(copy("Sign in with Apple to join", "先通过 Apple 登录，再加入"), systemImage: "apple.logo")
                                .foregroundStyle(Theme.text)
                        }
                        .accessibilityIdentifier("joinSignIn")
                    } footer: {
                        Text(copy("Joining a family needs Sign in with Apple.", "加入家庭要先通过 Apple 登录。"))
                    }
                    .listRowBackground(Theme.surface)
                } else {
                    Section {
                        if let name = account.account?.appleName {
                            Toggle(copy("Show my name (\(name))", "让家人看到我的名字（\(name)）"), isOn: $showName)
                                .tint(Theme.gold)
                        }
                        Button {
                            join()
                        } label: {
                            HStack {
                                if working { ProgressView() }
                                Text(copy("Join", "加入")).fontWeight(.semibold)
                            }
                            .foregroundStyle(normalized == nil ? Theme.faint : Theme.gold)
                        }
                        .disabled(normalized == nil || working)
                        .accessibilityIdentifier("joinFamily")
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
                    Button(copy("Cancel", "取消")) { dismiss() }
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
            return copy("\(inviter) invited you. The family has \(preview.members) people.", "\(inviter) 邀请你加入家庭，现在有 \(preview.members) 人。")
        }
        return copy("You're invited to a family of \(preview.members).", "邀请你加入一个 \(preview.members) 人的家庭。")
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
