import SwiftUI

/// The three ways to read, side by side, each with its own button:
/// photograph every page (best), just the cover (fastest), or read without
/// photographing anything (least effective).
struct ModesView: View {
    let copy: Copy
    let onWholeBook: () -> Void
    let onCoverOnly: () -> Void
    let onReadWithoutScanning: () -> Void
    /// The reading language: some have no keyword list yet.
    var language: ReadingLanguage = .english
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(String(localized: "Three ways to read"))
                        .font(Theme.serif(24, weight: .semibold))
                        .foregroundStyle(Theme.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    CircleIconButton(systemName: "xmark", label: String(localized: "Close")) { dismiss() }
                }
                .padding(.bottom, 4)

                card(
                    title: String(localized: "Every page"),
                    badge: String(localized: "Best"),
                    highlighted: true,
                    rows: [
                        (String(localized: "Photos"), String(localized: "The cover, every page, the barcode on the back"), false),
                        (String(localized: "Wait"), String(localized: "A few seconds a page; start reading once page 1 is ready"), false),
                        (String(localized: "Sounds"), String(localized: "A sound for every line, and pages follow your reading"), false),
                        (String(localized: "Sent"), String(localized: "Each page's words and a small copy of it (pictures can be turned off in Settings)"), true),
                    ]
                ) {
                    Button(String(localized: "Photograph every page")) { choose(onWholeBook) }
                        .buttonStyle(GoldButtonStyle(height: 48))
                        .accessibilityIdentifier("modesWholeBook")
                }

                card(
                    title: String(localized: "Just the cover"),
                    badge: String(localized: "Fastest"),
                    highlighted: false,
                    rows: [
                        (String(localized: "Photos"), String(localized: "The cover and the barcode on the back"), false),
                        (String(localized: "Wait"), String(localized: "A few seconds"), false),
                        (String(localized: "Sounds"), language.profile.hasKeywordLibrary
                            ? String(localized: "If another family shared this book, about as good as every page. If not, guessed from the cover, and better each time you read it")
                            : String(localized: "If another family shared this book, about as good as every page. If not, guessed from the cover; in \(language.displayName) those sounds wait for AI, so they come a little late"), false),
                        (String(localized: "Sent"), String(localized: "The cover's words and a small copy of it"), true),
                    ]
                ) {
                    Button(String(localized: "Photograph the cover")) { choose(onCoverOnly) }
                        .buttonStyle(OutlineButtonStyle())
                        .accessibilityIdentifier("modesCover")
                }

                card(
                    title: String(localized: "Without photos"),
                    badge: String(localized: "Least effective"),
                    highlighted: false,
                    dim: true,
                    rows: [
                        (String(localized: "Photos"), String(localized: "None"), false),
                        (String(localized: "Sounds"), language.profile.hasKeywordLibrary
                            ? String(localized: "Plays on keywords only, often a beat late")
                            : String(localized: "\(language.displayName) has no keyword list yet: most sounds wait for AI and come late, and none play offline"), false),
                        (String(localized: "Sent"), String(localized: "The words heard while you read"), true),
                        (String(localized: "Shelf"), String(localized: "Not kept on your shelf"), true),
                    ]
                ) {
                    Button(String(localized: "Read without photos anyway")) { choose(onReadWithoutScanning) }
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
