import SwiftUI

/// "Make this book better next time": asked once, from the summary page
/// after a reading. Says what's uploaded, what the AI does with it, how long
/// it's kept and what's shared, before the family decides.
struct ImprovementSheet: View {
    let copy: Copy
    let settings: ImprovementSettings
    let onAnswer: (_ enable: Bool, _ retention: ImprovementSettings.Retention, _ share: Bool) -> Void

    @State private var retention: ImprovementSettings.Retention = .sevenDays
    @State private var share = true
    private var perBook: Int { SubscriptionStore.shared.freeImprovementsPerBook }
    private var perMonth: Int { SubscriptionStore.shared.freeImprovementsPerMonth }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(copy("Make this book better next time", "让这本书下次更好"))
                        .font(Theme.serif(26, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Text(copy(
                        "PageChime can learn from your readings: sounds that didn't play, played wrong or late, and pages it lost.",
                        "PageChime 可以从你的朗读里学：没响的、响错的、响晚了的音效，还有跟丢的页。"
                    ))
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                item("arrow.up.doc", copy("What's uploaded", "会上传什么"), copy(
                    "The words heard while reading, which sounds played and when, what you marked wrong, your rating, and the words of the book's pages. Never your voice or the photos.",
                    "读书时听到的文字、哪些音效在什么时候响了、你说不对的地方和打分，还有这本书每页的文字。不上传声音，也不上传照片。"
                ))
                item("sparkles", copy("What the AI does", "AI 做什么"), copy(
                    "The PageChime server has OpenAI compare the reading with the book and fix its sounds: adds what was missing, swaps what you marked wrong, picks earlier words for late sounds. The next time you open the book it uses the new plan, and the shelf shows its version.",
                    "PageChime 服务器让 OpenAI 对照这本书和你的朗读，修好音效：补上漏掉的，换掉你说不对的，让晚了的早点响。下次打开这本书时自动用新方案，书架上会标「第 N 版」。"
                ))
                item("clock", copy("Only when needed", "只在需要时上传"), copy(
                    "Only after you mark a sound wrong, give 1–3 stars, or when it notices several problems. Otherwise the reading stays on this phone and adds up with the next ones.",
                    "只在你点过「这个不对」、打了 1–3 星，或者问题比较多时才上传。其他时候记录只留在手机上，和之后几次的一起累计。"
                ))

                VStack(alignment: .leading, spacing: 10) {
                    Text(copy("Keep the uploaded words at most", "上传的文字最多保存多久"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    Picker(copy("Keep for", "保存期限"), selection: $retention) {
                        ForEach(ImprovementSettings.Retention.allCases) { option in
                            Text(option.label(copy)).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("improveRetention")
                    Text(copy(
                        "Deleted from the server as soon as the book is improved, usually within a day; if it hasn't been by then, after this long. The improved sound plan has no words in it and stays.",
                        "改进一做完就从服务器删除，通常一天之内；如果到期还没改进，也会删除。改进后的音效方案不含文字，会一直保留。"
                    ))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(isOn: $share) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(copy("Share improvements with other families", "把改进分享给其他家庭"))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Theme.text)
                        Text(copy(
                            "For books with a photographed barcode: only which sounds go where, with the words as unreadable hashes. Never the text, what was heard, or photos.",
                            "拍了封底条码的书：只分享哪里配什么音效，触发词是不可读的哈希。不分享文字、听到的话和照片。"
                        ))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(Theme.gold)
                .accessibilityIdentifier("improveShare")

                Text(copy(
                    "Free: improvements you share aren't limited. Without sharing (or for a book without a barcode), each book is improved up to \(perBook) times a month, \(perMonth) in all. You can change all of this in Settings.",
                    "免费版：分享的改进不限次数；不分享（或者书没有条码）时，每本书每月最多改进 \(perBook) 次，每月一共 \(perMonth) 次。以上都可以之后在设置里改。"
                ))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("improveFreeNote")
            }
            .padding(.horizontal, 22)
            .padding(.top, 28)
            .padding(.bottom, 16)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 6) {
                Button(copy("Turn on", "开启")) { onAnswer(true, retention, share) }
                    .buttonStyle(GoldButtonStyle(height: 54))
                    .accessibilityIdentifier("improveTurnOn")
                Button(copy("Not now", "暂不")) { onAnswer(false, retention, share) }
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("improveNotNow")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 8)
            .background(Theme.night)
        }
        .background(Theme.night.ignoresSafeArea())
        .presentationDetents([.large])
        .onAppear {
            retention = settings.retention
            share = settings.share
        }
    }

    private func item(_ icon: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 17))
                .foregroundStyle(Theme.gold)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
                Text(detail)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
