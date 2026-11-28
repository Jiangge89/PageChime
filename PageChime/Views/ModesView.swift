import SwiftUI

/// The three ways to read, side by side, each with its own button:
/// photograph every page (best), just the cover (fastest), or read without
/// photographing anything (least effective).
struct ModesView: View {
    let copy: Copy
    let onWholeBook: () -> Void
    let onCoverOnly: () -> Void
    let onReadWithoutScanning: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(copy("Three ways to read", "三种读法"))
                        .font(Theme.serif(24, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    CircleIconButton(systemName: "xmark", label: copy("Close", "关闭")) { dismiss() }
                }
                .padding(.bottom, 4)

                card(
                    title: copy("Every page", "拍整本"),
                    badge: copy("Best", "效果最好"),
                    highlighted: true,
                    rows: [
                        (copy("Photos", "要拍"), copy("The cover, every page, the barcode on the back", "封面、每一页、封底条码"), false),
                        (copy("Wait", "准备"), copy("A few seconds a page; start reading once page 1 is ready", "每页几秒；第 1 页好了就能开始读"), false),
                        (copy("Sounds", "效果"), copy("A sound for every line, and pages follow your reading", "每句都有对应音效，自动跟页"), false),
                        (copy("Sent", "上传"), copy("Each page's words and a small copy of it (pictures can be turned off in Settings)", "每页文字和缩小图（图可以在设置里关掉）"), true),
                    ]
                ) {
                    Button(copy("Photograph every page", "拍整本")) { choose(onWholeBook) }
                        .buttonStyle(GoldButtonStyle(height: 48))
                        .accessibilityIdentifier("modesWholeBook")
                }

                card(
                    title: copy("Just the cover", "只拍封面"),
                    badge: copy("Fastest", "最快"),
                    highlighted: false,
                    rows: [
                        (copy("Photos", "要拍"), copy("The cover and the barcode on the back", "封面和封底条码"), false),
                        (copy("Wait", "准备"), copy("A few seconds", "几秒"), false),
                        (copy("Sounds", "效果"), copy(
                            "If another family shared this book, about as good as every page. If not, guessed from the cover, and better each time you read it",
                            "有人分享过：和拍整本差不多。没人分享过：按封面推测，读过几遍会越来越准"
                        ), false),
                        (copy("Sent", "上传"), copy("The cover's words and a small copy of it", "封面文字和缩小图"), true),
                    ]
                ) {
                    Button(copy("Photograph the cover", "只拍封面")) { choose(onCoverOnly) }
                        .buttonStyle(OutlineButtonStyle())
                        .accessibilityIdentifier("modesCover")
                }

                card(
                    title: copy("Without photos", "直接读"),
                    badge: copy("Least effective", "效果最差"),
                    highlighted: false,
                    dim: true,
                    rows: [
                        (copy("Photos", "要拍"), copy("None", "什么都不用拍"), false),
                        (copy("Sounds", "效果"), copy("Plays on keywords only, often a beat late", "只按关键词响，常常慢半拍"), false),
                        (copy("Sent", "上传"), copy("The words heard while you read", "读的时候听到的文字"), true),
                        (copy("Shelf", "书架"), copy("Not kept on your shelf", "不会留在书架上"), true),
                    ]
                ) {
                    Button(copy("Read without photos anyway", "还是直接读")) { choose(onReadWithoutScanning) }
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(Theme.gold)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityIdentifier("modesNoBook")
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 20)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.surfaceLow.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .preferredColorScheme(.dark)
    }

    /// Picks that way of reading; it starts once the sheet has closed.
    private func choose(_ action: @escaping () -> Void) {
        action()
        dismiss()
    }

    private func card<Action: View>(
        title: String, badge: String, highlighted: Bool, dim: Bool = false,
        rows: [(String, String, Bool)], @ViewBuilder action: () -> Action
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(badge)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(highlighted ? Theme.gold : dim ? Theme.faint : Theme.highlight)
            }
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 5) {
                ForEach(rows.indices, id: \.self) { index in
                    GridRow {
                        Text(rows[index].0)
                            .foregroundStyle(Theme.faint)
                            .frame(minWidth: 52, alignment: .leading)
                        Text(rows[index].1)
                            .foregroundStyle(rows[index].2 ? Theme.muted : Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.system(size: 13))
                }
            }
            action()
        }
        .padding(14)
        .background(dim ? Color(hex: 0x131A3A) : Theme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(highlighted ? Theme.gold : Theme.line, lineWidth: highlighted ? 2 : 1)
        )
        .accessibilityElement(children: .contain)
    }
}
