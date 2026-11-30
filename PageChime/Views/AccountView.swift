import AuthenticationServices
import SwiftUI

/// The account row in Settings: sign in (optional), or, signed in, how the
/// shelf is syncing, sign out and delete the account.
struct AccountSection: View {
    let copy: Copy
    @ObservedObject var account: AccountStore = .shared
    @State private var confirmingSignOut = false
    @State private var showDelete = false

    var body: some View {
        if account.isAvailable {
            Section {
                if account.isSignedIn {
                    HStack {
                        Label(copy("Signed in with Apple", "已通过 Apple 登录"), systemImage: "apple.logo")
                        Spacer()
                    }
                    .accessibilityIdentifier("accountSignedIn")
                    HStack {
                        Text(account.family != nil ? copy("Family bookshelf", "家庭书架") : copy("Bookshelf", "书架"))
                        Spacer()
                        Text(syncText).foregroundStyle(.secondary)
                            .accessibilityIdentifier("accountSyncState")
                    }
                    FamilyRow(copy: copy, account: account)
                    // Presentations hang off the rows: on a Form section they
                    // would be spread over every row.
                    Button(copy("Sign out", "退出登录")) { confirmingSignOut = true }
                        .accessibilityIdentifier("signOut")
                        .confirmationDialog(copy("Sign out?", "退出登录？"), isPresented: $confirmingSignOut, titleVisibility: .visible) {
                            Button(copy("Sign out", "退出登录")) {
                                Task { await account.signOut() }
                            }
                            .accessibilityIdentifier("confirmSignOut")
                        } message: {
                            Text(copy(
                                "The books on this phone stay here and stop syncing. Your books on the server stay too; sign in again to get them back.",
                                "这台手机上的书会留在手机上，不再同步。服务器上的书也会保留，再次登录就能找回。"
                            ))
                        }
                    Button(copy("Delete account", "删除账号"), role: .destructive) { showDelete = true }
                        .accessibilityIdentifier("deleteAccount")
                        .sheet(isPresented: $showDelete) {
                            DeleteAccountView(copy: copy, account: account)
                        }
                } else {
                    NavigationLink {
                        SignInView(copy: copy)
                    } label: {
                        Label(copy("Sign in with Apple", "通过 Apple 登录"), systemImage: "apple.logo")
                            .foregroundStyle(Theme.text)
                    }
                    .accessibilityIdentifier("openSignIn")
                    FamilyRow(copy: copy, account: account)
                }
            } header: {
                Text(copy("Account", "账号"))
            } footer: {
                Text(account.family != nil
                    ? copy(
                        "Your family shares this bookshelf: books anyone adds appear on everyone's phones.",
                        "你和家人共用这个书架：谁加的书，大家的手机上都有。"
                    )
                    : account.isSignedIn
                    ? copy(
                        "Your books are kept on the PageChime server and appear on every iPhone and iPad signed in with this Apple ID.",
                        "你的书存在 PageChime 服务器上，用这个 Apple ID 登录的 iPhone 和 iPad 都能看到。"
                    )
                    : copy(
                        "Optional. Sign in to keep your bookshelf when you change phones. Everything works without it.",
                        "可选。登录后换手机书架也不会丢。不登录也能用全部功能。"
                    ))
            }
            .listRowBackground(Theme.surface)
        }
    }

    private var syncText: String {
        switch account.syncState {
        case .idle: return copy("Synced", "已同步")
        case .syncing: return copy("Syncing…", "正在同步…")
        case .synced: return copy("Synced", "已同步")
        case .failed: return copy("Will sync when online", "联网后会自动同步")
        }
    }
}

/// What signing in gives you, and the Sign in with Apple button.
struct SignInView: View {
    let copy: Copy
    @ObservedObject var account: AccountStore = .shared
    @Environment(\.dismiss) private var dismiss
    @State private var challenge: (value: String, fetched: Date)?
    @State private var working = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(copy("Keep your bookshelf", "把书架存起来"))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("signInTitle")

                VStack(alignment: .leading, spacing: 14) {
                    benefit("iphone.and.arrow.forward", copy(
                        "Change phones or reinstall without losing a book.",
                        "换手机、重装 App，书都不会丢。"
                    ))
                    benefit("ipad.and.iphone", copy(
                        "Every iPhone and iPad signed in with your Apple ID shares the same bookshelf.",
                        "用同一个 Apple ID 登录的 iPhone、iPad 共用一个书架。"
                    ))
                    benefit("person.2", copy(
                        "Create a family and share one bookshelf with the people you read with.",
                        "可以建一个家庭，和一起读书的家人共用一个书架。"
                    ))
                    benefit("hand.raised", copy(
                        "We don't ask for your email. Sharing your name is up to you; only your family sees it.",
                        "不需要你的邮箱。名字给不给由你决定，只有家人能看到。"
                    ))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(copy("What's kept on the server", "服务器上会存什么"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(copy(
                        "Each book on your shelf: its title, ISBN, the words of each page, its sound plan, a small cover picture and the sounds you marked wrong. Only you, and your family if you make one, can see them, and they're deleted with the book or the account. The words heard while reading stay on this phone, unless you turn on \u{201C}Improve books after reading\u{201D}; then they're deleted from the server once the book is improved.",
                        "书架上的每本书：书名、ISBN、每页的文字、音效方案、封面小图和你标的「不对」。只有你（建了家庭的话还有家人）能看到，删除这本书或删除账号时一起删掉。读书时听到的文字只留在这台手机上；开启「读后改进」时会上传，改进完立即从服务器删除。"
                    ))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                SignInWithAppleButton(.signIn) { request in
                    // No email. The name is optional (Apple lets you edit or
                    // remove it) and only ever shown to your family.
                    request.requestedScopes = [.fullName]
                    if let challenge { request.nonce = AccountStore.nonce(for: challenge.value) }
                } onCompletion: { result in
                    complete(result)
                }
                .signInWithAppleButtonStyle(.white)
                .frame(height: 50)
                .disabled(challenge == nil || working)
                .opacity(challenge == nil || working ? 0.5 : 1)
                .accessibilityIdentifier("signInWithApple")

                if working {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text(copy("Signing in…", "正在登录…")).foregroundStyle(.secondary)
                    }
                }
                if let failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("signInError")
                }

                Text(copy(
                    "You don't have to sign in: PageChime works fully without an account, with your books kept on this phone only.",
                    "不登录也能用全部核心功能，书只存在这台手机上。"
                ))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .background(Theme.night)
        .navigationTitle(copy("Sign in with Apple", "通过 Apple 登录"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshChallenge() }
        .onChange(of: account.isSignedIn) { _, signedIn in
            if signedIn { dismiss() }
        }
    }

    private func benefit(_ icon: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .foregroundStyle(Theme.gold)
                .frame(width: 26)
            Text(text).foregroundStyle(Theme.text)
        }
    }

    /// Challenges last five minutes; the button needs one before it's tapped.
    private func refreshChallenge() async {
        while !Task.isCancelled {
            if challenge.map({ Date().timeIntervalSince($0.fetched) > 240 }) ?? true {
                if let value = try? await account.challenge() {
                    challenge = (value, Date())
                    failure = nil
                } else if challenge == nil {
                    failure = copy("Can't reach PageChime. Check the internet connection.", "连不上 PageChime，请检查网络。")
                }
            }
            // Fetches only when missing or old, so checking often is cheap.
            try? await Task.sleep(for: .seconds(challenge == nil ? 5 : 10))
        }
    }

    private func complete(_ result: Result<ASAuthorization, Error>) {
        switch result {
        case .failure(let error):
            if (error as? ASAuthorizationError)?.code == .canceled { return }
            failure = copy("Sign in didn't work. Please try again.", "登录没有成功，请再试一次。")
        case .success(let authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential, let challenge else { return }
            // Each challenge is used once.
            self.challenge = nil
            working = true
            failure = nil
            Task {
                do {
                    try await account.signIn(with: credential, challenge: challenge.value)
                } catch {
                    failure = copy("Sign in didn't work. Please try again.", "登录没有成功，请再试一次。")
                }
                // The challenge loop in `.task` fetches a new one.
                working = false
            }
        }
    }
}

/// Confirms deleting the account: what goes, and what stays and why.
struct DeleteAccountView: View {
    let copy: Copy
    @ObservedObject var account: AccountStore
    @Environment(\.dismiss) private var dismiss
    @State private var working = false
    @State private var failed = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(copy("Delete your account?", "删除账号？"))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .accessibilityIdentifier("deleteAccountTitle")

                    group(copy("Deleted from the server", "会从服务器上删除"), [
                        copy("Every book on your cloud shelf: the words of its pages, its sound plan, its cover picture and what you marked wrong",
                             "云端书架上的每本书：每页的文字、音效方案、封面小图和你标的「不对」"),
                        copy("The account, the phones and iPads signed in to it, and PageChime's access to your Apple ID",
                             "账号本身、登录过的手机和 iPad，以及 PageChime 使用你 Apple ID 的授权"),
                    ], icon: "trash", tint: .red)

                    group(copy("Stays", "会保留"), [
                        copy("The books on this phone stay here, as if you'd never signed in.",
                             "这台手机上的书会留在手机上，和没登录时一样。"),
                        copy("Sound plans shared by ISBN stay: they hold only which sounds go where and unreadable hashes, never the text or photos, can't be traced to you, and other families reading the same book rely on them.",
                             "按 ISBN 分享出去的音效方案会保留：里面只有哪里配什么音效和不可读的哈希，没有文字和照片，也看不出是谁分享的；其他家庭读同一本书时要用到。"),
                    ], icon: "checkmark.circle", tint: Theme.gold)

                    if let family = account.family {
                        group(copy("Your family", "你的家庭"), [familyDeletionNote(family, copy: copy)], icon: "person.2", tint: Theme.gold)
                            .accessibilityIdentifier("deleteAccountFamily")
                    }

                    Text(copy("This can't be undone.", "删除后不能恢复。"))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if failed {
                        Text(copy("Couldn't delete the account. Check the internet connection and try again.",
                                  "没能删除账号，请检查网络后再试。"))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("deleteAccountError")
                    }

                    Button(role: .destructive) {
                        delete()
                    } label: {
                        HStack {
                            if working { ProgressView().tint(.white) }
                            Text(copy("Delete account", "删除账号")).fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Color.red.opacity(working ? 0.5 : 0.85), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundStyle(.white)
                    }
                    .disabled(working)
                    .accessibilityIdentifier("confirmDeleteAccount")
                }
                .padding(20)
            }
            .background(Theme.night)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("Cancel", "取消")) { dismiss() }
                        .disabled(working)
                }
            }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled(working)
    }

    private func group(_ title: String, _ items: [String], icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            ForEach(items, id: \.self) { item in
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: icon).foregroundStyle(tint).frame(width: 22)
                    Text(item).font(.callout).foregroundStyle(Theme.text)
                }
            }
        }
    }

    private func delete() {
        working = true
        failed = false
        Task {
            do {
                try await account.deleteAccount()
                dismiss()
            } catch {
                failed = true
            }
            working = false
        }
    }
}
