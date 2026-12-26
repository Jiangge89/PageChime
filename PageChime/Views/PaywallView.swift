import StoreKit
import SwiftUI

/// The subscription page: what free and subscribed get (design doc 10.2),
/// the App Store's own purchase sheet with the free trial, and restore
/// purchases. The free numbers come from the server.
struct PaywallView: View {
    let copy: Copy
    @ObservedObject var store: SubscriptionStore
    /// Why it opened by itself, said first (nil when the family opened it).
    var reason: String? = nil
    @Environment(\.dismiss) private var dismiss

    /// Apple's standard licence agreement, until PageChime has its own terms.
    static let termsURL = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
    /// The site in site/ (docs/website.md).
    static var privacyURL: URL { page("privacy") }
    static var supportURL: URL { page("support") }

    /// The website has each page in every app language: English at the top,
    /// the others in a folder of their own.
    private static func page(_ name: String) -> URL {
        let folder = AppLanguage.current == "en" ? "" : AppLanguage.current.lowercased() + "/"
        return URL(string: "https://pagechime.cliffdao.com/\(folder)\(name)/")!
    }

    var body: some View {
        SubscriptionStoreView(productIDs: SubscriptionStore.productIDs) {
            marketing
        }
        .subscriptionStoreButtonLabel(.multiline)
        .subscriptionStoreControlStyle(.picker)
        .storeButton(.visible, for: .restorePurchases)
        .storeButton(.visible, for: .cancellation)
        .subscriptionStorePolicyDestination(url: Self.termsURL, for: .termsOfService)
        .subscriptionStorePolicyDestination(url: Self.privacyURL, for: .privacyPolicy)
        .onInAppPurchaseCompletion { _, result in
            if case .success(.success) = result {
                await store.refresh()
                dismiss()
            }
        }
        .tint(Theme.gold)
        .containerBackground(Theme.night, for: .subscriptionStoreFullHeight)
        .preferredColorScheme(.dark)
        .accessibilityIdentifier("paywall")
    }

    private var marketing: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let reason {
                Text(reason)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.gold.opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("paywallReason")
            }
            Text(String(localized: "PageChime Plus"))
                .font(Theme.serif(28, weight: .semibold))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(store.isEligibleForTrial
                ? String(localized: "Try everything free for 7 days. Cancel any time in the App Store.")
                : String(localized: "Every book, every reading, at its best."))
                .font(.system(size: 15))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            PlanComparison(copy: copy, store: store)
            Text(String(localized: "Reading is never limited on the free plan; the limits are only on the AI work that costs money."))
            .font(.system(size: 12))
            .foregroundStyle(Theme.faint)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, 24)
    }
}

/// Free and subscribed, side by side (design doc 10.2).
struct PlanComparison: View {
    let copy: Copy
    @ObservedObject var store: SubscriptionStore

    private var rows: [(String, String, String)] {
        let scans = store.freeScansPerMonth
        let readings = store.freeReadingsPerDay
        let perBook = store.freeImprovementsPerBook
        let perMonth = store.freeImprovementsPerMonth
        return [
            (String(localized: "Books and bookshelf"), String(localized: "Unlimited"), String(localized: "Unlimited")),
            (String(localized: "Books another family shared"), String(localized: "Full sounds"), String(localized: "Full sounds")),
            (String(localized: "New books, with their pictures"),
             String(localized: "\(scans) a month, then words only"), String(localized: "Unlimited")),
            (String(localized: "Reading without photos"),
             String(localized: "Live analysis for \(readings) readings a day, then keywords"), String(localized: "Unlimited")),
            (String(localized: "Better after each reading"),
             String(localized: "Unlimited when shared; otherwise \(perBook) per book and \(perMonth) in all a month"),
             String(localized: "Unlimited, shared or not")),
            (String(localized: "Family"), String(localized: "Join one"), String(localized: "Create one: up to 6 people, all with Plus")),
        ]
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("")
                Text(String(localized: "Free")).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
                Text(String(localized: "Plus")).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.gold)
            }
            ForEach(rows.indices, id: \.self) { index in
                let row = rows[index]
                GridRow(alignment: .top) {
                    Text(row.0).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.text)
                    Text(row.1).font(.system(size: 13)).foregroundStyle(Theme.muted)
                    Text(row.2).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.gold)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Before the camera, when this month's free whole-book scans are used up:
/// a book can still be added, in one of these ways, or the trial started.
struct FreeScansUsedUpView: View {
    enum Choice {
        /// The barcode first: a shared book costs nothing; otherwise words only.
        case barcodeFirst
        case coverOnly
        /// Every page, analyzed from its words only.
        case wordsOnly
        case subscribe
    }

    let copy: Copy
    let scansPerMonth: Int
    let trialAvailable: Bool
    let onChoice: (Choice) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    Text(String(localized: "This month's \(scansPerMonth) free books are used up"))
                        .font(Theme.serif(24, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    CircleIconButton(systemName: "xmark", label: String(localized: "Close")) { dismiss() }
                }
                Text(String(localized: "You can still add this book and read it with sounds. Pick a way, or start the free trial. Back to \(scansPerMonth) on the 1st of next month."))
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)

                option(.barcodeFirst, symbol: "barcode.viewfinder",
                       title: String(localized: "Photograph the barcode first"),
                       detail: String(localized: "Then every page. If another family shared this book it doesn't count and is as good as ever; if not, the pages are analyzed from their words."),
                       identifier: "usedUpBarcode")
                option(.coverOnly, symbol: "rectangle.portrait",
                       title: String(localized: "Just the cover"),
                       detail: String(localized: "A few seconds; sounds guessed from the cover."),
                       identifier: "usedUpCover")
                option(.wordsOnly, symbol: "doc.plaintext",
                       title: String(localized: "Every page, words only"),
                       detail: String(localized: "A sound for every line it reads; sounds only drawn in the pictures are missed."),
                       identifier: "usedUpWordsOnly")

                Button {
                    choose(.subscribe)
                } label: {
                    Text(trialAvailable ? String(localized: "Start the 7-day free trial") : String(localized: "Subscribe"))
                }
                .buttonStyle(GoldButtonStyle(height: 54))
                .padding(.top, 8)
                .accessibilityIdentifier("usedUpTrial")
                Text(String(localized: "Subscribed, every new book is analyzed with its pictures."))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity)
            }
            .padding(20)
        }
        .background(Theme.night.ignoresSafeArea())
        .presentationDetents([.large])
        .accessibilityIdentifier("freeScansUsedUp")
    }

    private func choose(_ choice: Choice) {
        onChoice(choice)
        dismiss()
    }

    private func option(_ choice: Choice, symbol: String, title: String, detail: String, identifier: String) -> some View {
        Button {
            choose(choice)
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol).font(.system(size: 22)).frame(width: 28).foregroundStyle(Theme.gold)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.system(size: 16, weight: .bold)).foregroundStyle(Theme.text)
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1) }
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }
}
