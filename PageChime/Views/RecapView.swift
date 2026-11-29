import SwiftUI

/// "The end": a short look back at the reading just finished, a rating,
/// what was marked wrong, and (after reading without photos) a nudge to
/// photograph the cover.
struct RecapView: View {
    let copy: Copy
    let story: StoryProgress?
    /// What happened while reading.
    var record: ReadingRecord?
    let onDone: () -> Void
    var onRate: (Int) -> Void = { _ in }
    /// After reading without photos: photograph the cover for next time.
    var onPhotographCover: (() -> Void)?
    /// After reading a book on the shelf, until the family answers: ask
    /// whether to turn on improvement (opens the sheet).
    var onAskImprovement: (() -> Void)?
    /// Improvement is on: this reading goes if it needs to.
    var improvementOn = false

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 8) {
                    Text(String(localized: "The end."))
                        .font(Theme.serif(40, weight: .semibold))
                        .foregroundStyle(Theme.text)
                    if let story { subtitle(story) }
                }
                .padding(.top, 36)

                if let story {
                    HStack(spacing: 10) {
                        stat("\(story.soundCount)", story.soundCount == 1 ? String(localized: "sound") : String(localized: "sounds"))
                            .accessibilityIdentifier("recapSounds")
                        if let followed = followedPages(story) {
                            stat(followed, String(localized: "pages followed"))
                                .accessibilityIdentifier("recapFollowed")
                        }
                        stat("\(wrong.count)", String(localized: "marked wrong"))
                            .accessibilityIdentifier("recapWrong")
                    }

                    rating

                    if let line = wrongLine(story) {
                        Text(line)
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.success)
                            .multilineTextAlignment(.center)
                            .accessibilityIdentifier("recapWrongLine")
                    }

                    if story.mode == .noBook, let onPhotographCover {
                        coverPrompt(onPhotographCover)
                    }

                    if let onAskImprovement {
                        improvePrompt(onAskImprovement)
                    } else if improvementOn {
                        Label(
                            copy("Improving this book is on: if tonight's reading needs it, it's sent when you leave.",
                                 "读后改进已开启：如果这次需要改进，离开这一页时会自动上传。"),
                            systemImage: "sparkles"
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .accessibilityIdentifier("recapImprovementOn")
                    }

                    if !story.soundIDs.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(String(localized: "Tonight's sounds"))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.muted)
                            FlowLayout(spacing: 8) {
                                ForEach(story.soundIDs.prefix(12), id: \.self) { id in
                                    chip(SoundName.scene(id), dim: false)
                                }
                                if story.soundIDs.count > 12 {
                                    chip(String(localized: "+ \(story.soundIDs.count - 12) more"), dim: true)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Button(String(localized: "Back to your shelf"), action: onDone)
                .buttonStyle(GoldButtonStyle(height: 58))
                .accessibilityIdentifier("recapDone")
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(Theme.night)
        }
    }

    private var wrong: [ReadingRecord.Wrong] { record?.wrong ?? [] }

    private func subtitle(_ story: StoryProgress) -> some View {
        let minutes = minutes(story)
        return HStack(spacing: 6) {
            if let title = record?.bookTitle, !title.isEmpty {
                Text(title).lineLimit(1)
                Text("·")
            }
            Text(String(localized: "\(minutes) minutes"))
                .accessibilityIdentifier("recapMinutes")
            if story.pages > 0 {
                Text("·")
                Text(String(localized: "\(story.pages) pages"))
                    .accessibilityIdentifier("recapPages")
            }
        }
        .font(.system(size: 14))
        .foregroundStyle(Theme.muted)
    }

    /// Pages reached by following the reading (the first counts), of those read.
    private func followedPages(_ story: StoryProgress) -> String? {
        guard story.mode == .wholeBook, story.pages > 0, let record else { return nil }
        return "\(min(record.followedTurns + 1, story.pages))/\(story.pages)"
    }

    private func wrongLine(_ story: StoryProgress) -> String? {
        guard story.mode != .noBook, let last = wrong.last else { return nil }
        let name = SoundName.display(last.soundID)
        if wrong.count > 1 {
            return String(localized: "The \(wrong.count) sounds you marked wrong won't play there next time.")
        }
        return last.replacement.map { String(localized: "Next time “\(SoundName.display($0))” plays there instead of “\(name)”.") }
            ?? String(localized: "“\(name)”, which you marked wrong, won't play there next time.")
    }

    private var rating: some View {
        VStack(spacing: 10) {
            Text(String(localized: "How was it tonight?"))
                .font(.system(size: 15))
                .foregroundStyle(Theme.text)
            HStack(spacing: 8) {
                ForEach(1...5, id: \.self) { stars in
                    Button {
                        onRate(stars)
                    } label: {
                        Image(systemName: (record?.rating ?? 0) >= stars ? "star.fill" : "star")
                            .font(.system(size: 20))
                            .foregroundStyle((record?.rating ?? 0) >= stars ? Theme.gold : Color(hex: 0x5A6290))
                            .frame(width: 44, height: 44)
                            .background(Theme.surface, in: Circle())
                    }
                    .accessibilityLabel(String(localized: "\(stars) stars"))
                    .accessibilityValue(record?.rating == stars ? String(localized: "Chosen") : "")
                    .accessibilityIdentifier("rate\(stars)")
                }
            }
            .disabled(record == nil)
        }
    }

    /// Reading without photos works least well; the cover is enough to do better.
    private func coverPrompt(_ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Want it better next time?"))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(record.map { !$0.language.profile.hasKeywordLibrary } == true
                ? String(localized: "In \(record?.language.displayName ?? ""), reading without photos has to wait for AI, so sounds come late. Just photograph the cover: the book goes on your shelf, and its sounds get ready before you read.")
                : String(localized: "Just photograph the cover. The book goes on your shelf, and its sounds get ready before you read."))
            .font(.system(size: 14))
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            Button(String(localized: "Photograph the cover"), action: action)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.gold)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.gold, lineWidth: 1))
                .accessibilityIdentifier("recapPhotographCover")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    /// "Make this book better next time", until the family answers.
    private func improvePrompt(_ action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("Make this book better next time", "让这本书下次更好"))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(copy(
                "When a reading goes wrong, PageChime can send it to be analyzed and fix the book's sounds for next time.",
                "读得不顺的时候，PageChime 可以把这次的记录送去分析，下次读时音效更准。"
            ))
            .font(.system(size: 14))
            .foregroundStyle(Theme.muted)
            .fixedSize(horizontal: false, vertical: true)
            Button(copy("See what it does", "看看会做什么"), action: action)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.gold)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.gold, lineWidth: 1))
                .accessibilityIdentifier("recapImprove")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.line, lineWidth: 1))
    }

    private func minutes(_ story: StoryProgress) -> Int {
        let end = story.endedAt ?? Date()
        return max(1, Int((end.timeIntervalSince(story.startedAt) / 60).rounded()))
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.text)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private func chip(_ text: String, dim: Bool) -> some View {
        Text(text)
            .font(.system(size: 14))
            .foregroundStyle(dim ? Theme.muted : Theme.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Theme.surface, in: Capsule())
    }
}

/// Wraps its children onto new lines, like words in a paragraph.
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) -> CGSize {
        let rows = arrange(subviews, width: proposal.width ?? .infinity)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, width: bounds.width) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [Row] {
        var rows: [Row] = [Row()]
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let extra = rows[rows.count - 1].indices.isEmpty ? size.width : size.width + spacing
            if rows[rows.count - 1].width + extra > width, !rows[rows.count - 1].indices.isEmpty {
                rows.append(Row())
            }
            let isFirst = rows[rows.count - 1].indices.isEmpty
            rows[rows.count - 1].indices.append(index)
            rows[rows.count - 1].width += isFirst ? size.width : size.width + spacing
            rows[rows.count - 1].height = max(rows[rows.count - 1].height, size.height)
        }
        return rows
    }
}
