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
    static let privacyURL = URL(string: "https://pagechime.cliffdao.com/privacy/")!
    static let supportURL = URL(string: "https://pagechime.cliffdao.com/support/")!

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
            Text(copy("PageChime Plus", "PageChime 订阅"))
                .font(Theme.serif(28, weight: .semibold))
                .foregroundStyle(Theme.text)
                .accessibilityAddTraits(.isHeader)
            Text(store.isEligibleForTrial
                ? copy("Try everything free for 7 days. Cancel any time in the App Store.", "先免费试用 7 天，所有功能都能用。随时可以在 App Store 里取消。")
                : copy("Every book, every reading, at its best.", "每本书、每次读，都是最好的效果。"))
                .font(.system(size: 15))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            PlanComparison(copy: copy, store: store)
            Text(copy(
                "Reading is never limited on the free plan; the limits are only on the AI work that costs money.",
                "免费版读书不限本数，只限制真正花钱的 AI 分析。"
            ))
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
        let free = store.plan?.free
        let scans = store.freeScansPerMonth
        let readings = store.freeReadingsPerDay
        let members = free?.familyMembers ?? 2
        let perBook = store.freeImprovementsPerBook
        let perMonth = store.freeImprovementsPerMonth
        return [
            (copy("Books and bookshelf", "读多少本、书架"), copy("Unlimited", "不限"), copy("Unlimited", "不限")),
            (copy("Books another family shared", "有人分享过的书"), copy("Full sounds", "完整体验"), copy("Full sounds", "完整体验")),
            (copy("New books, with their pictures", "新书整本带图分析"),
             copy("\(scans) a month, then words only", "每月 \(scans) 本，之后只分析文字"), copy("Unlimited", "不限")),
            (copy("Reading without photos", "不拍书直接读"),
             copy("Live analysis for \(readings) readings a day, then keywords", "每天前 \(readings) 遍有实时分析，之后只按关键词"), copy("Unlimited", "不限")),
            (copy("Better after each reading", "读后改进"),
             copy("Unlimited when shared; otherwise \(perBook) per book and \(perMonth) in all a month",
                  "分享给其他家庭时不限；不分享每本书每月 \(perBook) 次、每月共 \(perMonth) 次"),
             copy("Unlimited, shared or not", "不限，分不分享都行")),
            (copy("Family sharing", "家庭共享"), copy("\(members) people", "\(members) 个人"), copy("The whole family", "整个家庭")),
        ]
    }

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
            GridRow {
                Text("")
                Text(copy("Free", "免费")).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.muted)
                Text(copy("Plus", "订阅")).font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.gold)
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
                    Text(copy("This month's \(scansPerMonth) free books are used up", "本月 \(scansPerMonth) 本免费整本分析用完了"))
                        .font(Theme.serif(24, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    CircleIconButton(systemName: "xmark", label: copy("Close", "关闭")) { dismiss() }
                }
                Text(copy(
                    "You can still add this book and read it with sounds. Pick a way, or start the free trial. Back to \(scansPerMonth) on the 1st of next month.",
                    "这本书照样能加、能带音效读。选一种方式，或者开始免费试用。下个月 1 日恢复 \(scansPerMonth) 本。"
                ))
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.bottom, 4)

                option(.barcodeFirst, symbol: "barcode.viewfinder",
                       title: copy("Photograph the barcode first", "先拍封底条码"),
                       detail: copy(
                        "Then every page. If another family shared this book it doesn't count and is as good as ever; if not, the pages are analyzed from their words.",
                        "再拍每一页。有人分享过这本书：不占额度，效果和拍整本一样；没人分享过：只分析每页的文字。"),
                       identifier: "usedUpBarcode")
                option(.coverOnly, symbol: "rectangle.portrait",
                       title: copy("Just the cover", "只拍封面"),
                       detail: copy("A few seconds; sounds guessed from the cover.", "几秒钟，按封面推测音效。"),
                       identifier: "usedUpCover")
                option(.wordsOnly, symbol: "doc.plaintext",
                       title: copy("Every page, words only", "拍整本，只分析文字"),
                       detail: copy("A sound for every line it reads; sounds only drawn in the pictures are missed.", "每句字都有音效；只画在图里的声音会漏掉。"),
                       identifier: "usedUpWordsOnly")

                Button {
                    choose(.subscribe)
                } label: {
                    Text(trialAvailable ? copy("Start the 7-day free trial", "免费试用 7 天") : copy("Subscribe", "订阅"))
                }
                .buttonStyle(GoldButtonStyle(height: 54))
                .padding(.top, 8)
                .accessibilityIdentifier("usedUpTrial")
                Text(copy("Subscribed, every new book is analyzed with its pictures.", "订阅后，所有新书都带图分析。"))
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
