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
                        Label(String(localized: "Signed in with Apple"), systemImage: "apple.logo")
                        Spacer()
                    }
                    .accessibilityIdentifier("accountSignedIn")
                    HStack {
                        Text(account.family != nil ? String(localized: "Family bookshelf") : String(localized: "Bookshelf"))
                        Spacer()
                        Text(syncText).foregroundStyle(.secondary)
                            .accessibilityIdentifier("accountSyncState")
                    }
                    FamilyRow(copy: copy, account: account)
                    // Presentations hang off the rows: on a Form section they
                    // would be spread over every row.
                    Button(String(localized: "Sign out")) { confirmingSignOut = true }
                        .accessibilityIdentifier("signOut")
                        .confirmationDialog(String(localized: "Sign out?"), isPresented: $confirmingSignOut, titleVisibility: .visible) {
                            Button(String(localized: "Sign out")) {
                                Task { await account.signOut() }
                            }
                            .accessibilityIdentifier("confirmSignOut")
                        } message: {
                            Text(String(localized: "The books on this phone stay here and stop syncing. Your books on the server stay too; sign in again to get them back."))
                        }
                    Button(String(localized: "Delete account"), role: .destructive) { showDelete = true }
                        .accessibilityIdentifier("deleteAccount")
                        .sheet(isPresented: $showDelete) {
                            DeleteAccountView(copy: copy, account: account)
                        }
                } else {
                    NavigationLink {
                        SignInView(copy: copy)
                    } label: {
                        Label(String(localized: "Sign in with Apple"), systemImage: "apple.logo")
                            .foregroundStyle(Theme.text)
                    }
                    .accessibilityIdentifier("openSignIn")
                    FamilyRow(copy: copy, account: account)
                }
            } header: {
                Text(String(localized: "Account"))
            } footer: {
                Text(account.family != nil
                    ? String(localized: "Your family shares this bookshelf: books anyone adds appear on everyone's phones.")
                    : account.isSignedIn
                    ? String(localized: "Your books are kept on the PageChime server and appear on every iPhone and iPad signed in with this Apple ID.")
                    : String(localized: "Optional. Sign in to keep your bookshelf when you change phones. Everything works without it."))
            }
            .listRowBackground(Theme.surface)
        }
    }

    private var syncText: String {
        switch account.syncState {
        case .idle: return String(localized: "Synced")
        case .syncing: return String(localized: "Syncing…")
        case .synced: return String(localized: "Synced")
        case .failed: return String(localized: "Will sync when online")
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
                Text(String(localized: "Keep your bookshelf"))
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .accessibilityIdentifier("signInTitle")

                VStack(alignment: .leading, spacing: 14) {
                    benefit("iphone.and.arrow.forward", String(localized: "Change phones or reinstall without losing a book."))
                    benefit("ipad.and.iphone", String(localized: "Every iPhone and iPad signed in with your Apple ID shares the same bookshelf."))
                    benefit("person.2", String(localized: "Create a family and share one bookshelf with the people you read with."))
                    benefit("hand.raised", String(localized: "We don't ask for your email. Sharing your name is up to you; only your family sees it."))
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text(String(localized: "What's kept on the server"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.text)
                    Text(String(localized: "Each book on your shelf: its title, ISBN, the words of each page, its sound plan, a small cover picture and the sounds you marked wrong. Only you, and your family if you make one, can see them, and they're deleted with the book or the account. The words heard while reading stay on this phone, unless you turn on \u{201C}Improve books after reading\u{201D}; then they're deleted from the server once the book is improved."))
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
                        Text(String(localized: "Signing in…")).foregroundStyle(.secondary)
                    }
                }
                if let failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(.orange)
                        .accessibilityIdentifier("signInError")
                }

                Text(String(localized: "You don't have to sign in: PageChime works fully without an account, with your books kept on this phone only."))
                .font(.footnote)
                .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .background(Theme.night)
        .navigationTitle(String(localized: "Sign in with Apple"))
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
                    failure = String(localized: "Can't reach PageChime. Check the internet connection.")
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
            failure = String(localized: "Sign in didn't work. Please try again.")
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
                    failure = String(localized: "Sign in didn't work. Please try again.")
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
                    Text(String(localized: "Delete your account?"))
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .accessibilityIdentifier("deleteAccountTitle")

                    group(String(localized: "Deleted from the server"), [
                        String(localized: "Every book on your cloud shelf: the words of its pages, its sound plan, its cover picture and what you marked wrong"),
                        String(localized: "The account, the phones and iPads signed in to it, and PageChime's access to your Apple ID"),
                    ], icon: "trash", tint: .red)

                    group(String(localized: "Stays"), [
                        String(localized: "The books on this phone stay here, as if you'd never signed in."),
                        String(localized: "Sound plans shared by ISBN stay: they hold only which sounds go where and unreadable hashes, never the text or photos, can't be traced to you, and other families reading the same book rely on them."),
                    ], icon: "checkmark.circle", tint: Theme.gold)

                    if let family = account.family {
                        group(String(localized: "Your family"), [familyDeletionNote(family, copy: copy)], icon: "person.2", tint: Theme.gold)
                            .accessibilityIdentifier("deleteAccountFamily")
                    }

                    Text(String(localized: "This can't be undone."))
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)

                    if failed {
                        Text(String(localized: "Couldn't delete the account. Check the internet connection and try again."))
                            .font(.footnote)
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("deleteAccountError")
                    }

                    Button(role: .destructive) {
                        delete()
                    } label: {
                        HStack {
                            if working { ProgressView().tint(.white) }
                            Text(String(localized: "Delete account")).fontWeight(.semibold)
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
                    Button(String(localized: "Cancel")) { dismiss() }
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
