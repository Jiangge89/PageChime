import SwiftUI

/// After photographing the book: how far each page has got, what's wrong
/// with the ones that need attention, and a way to start reading as soon as
/// page 1 is ready.
struct BookReadyView: View {
    let copy: Copy
    let chinese: Bool
    let pages: [BookPage]
    var understandingBook = false
    var downloads: BookDownloads?
    var isbn: String?
    /// "Better with every reading": the book's plan version, what the last
    /// improvement changed, and whether one is on its way (BookImprover).
    var improvement: StoredBook?
    /// The family shares its improvements (Settings), for the thanks below.
    var sharingImprovements = true
    let onBack: () -> Void
    let onAddPages: () -> Void
    let onRetake: (Int) -> Void
    let onRetry: (Int) -> Void
    let onStart: () -> Void

    @State private var openPage: Int?

    private var progress: BookProgress { BookProgress(pages, understandingBook: understandingBook, downloads: downloads) }
    private var canStart: Bool { pages.first?.isSettled == true }

    var body: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 24)
                .padding(.top, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    summary
                    VStack(spacing: 10) {
                        ForEach(pages) { page in
                            row(page)
                        }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .padding(.bottom, 16)
            }
        }
        .safeAreaInset(edge: .bottom) { startBar }
        .sheet(item: Binding(get: { openPage.flatMap { number in pages.first { $0.number == number } } },
                             set: { openPage = $0?.number })) { page in
            PageDetailView(copy: copy, chinese: chinese, page: page) {
                openPage = nil
                onRetake(page.number)
            } onRetry: {
                onRetry(page.number)
            }
            .presentationDetents([.large])
        }
    }

    private var topBar: some View {
        HStack {
            CircleIconButton(systemName: "chevron.left", label: copy("Back", "返回"), action: onBack)
            Spacer()
            Text(copy("Your book", "这本书"))
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.text)
            Spacer()
            CircleIconButton(systemName: "plus", label: copy("Photograph more pages", "继续拍"), action: onAddPages)
        }
    }

    // MARK: - Progress

    private var summary: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: progress.isDone ? "checkmark.circle" : "hourglass")
                    .foregroundStyle(progress.isDone ? Theme.success : Theme.gold)
                Text(summaryText)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("bookProgress")
            if !progress.isDone {
                ProgressView(value: progressValue, total: 1)
                    .tint(Theme.gold)
                if canStart {
                    Text(copy("The first pages are ready: you can start reading now.", "前面的页已经好了，现在就可以开始读"))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.success)
                        .accessibilityIdentifier("readyToStart")
                }
            }
            if let isbn {
                Text(sharedCount > 0
                    ? copy("ISBN \(isbn) · \(sharedCount) of \(pages.count) pages ready-made from families who photographed this book",
                           "ISBN \(isbn) · 有 \(sharedCount)/\(pages.count) 页直接用了其他家庭拍这本书时准备好的音效")
                    : copy("ISBN \(isbn) · this book's sounds will be ready-made for the next family (sound choices only, never its words)",
                           "ISBN \(isbn) · 这本书的音效方案会分享给下一个拍它的家庭（只有音效选择，不含书里的文字）"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("bookISBN")
            }
            if let line = improvementLine {
                Label(line, systemImage: "sparkles")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.gold)
                    .accessibilityIdentifier("bookVersion")
            }
            if let line = creditsLine {
                Label(line, systemImage: "person.2.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.gold)
                    .accessibilityIdentifier("bookCredits")
            }
            if let line = mySharingLine {
                Label(line, systemImage: "heart.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .accessibilityIdentifier("bookMySharing")
            }
            if attentionCount > 0 {
                Text(copy("\(attentionCount) \(attentionCount == 1 ? "page needs" : "pages need") a look, see below. Tap a page to retake it.",
                          "有 \(attentionCount) 页需要看一下，见下方。点一页可以重拍。"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    /// Reading the text, then the sounds, then downloads, as one bar.
    private var progressValue: Double {
        let p = progress
        guard p.total > 0 else { return 0 }
        let downloaded = p.downloads.map { $0.total == 0 ? 1 : Double($0.ready) / Double($0.total) } ?? 1
        return (Double(p.read) / Double(p.total)) * 0.3 + (Double(p.settled) / Double(p.total)) * 0.5 + downloaded * 0.2
    }

    private var improvementLine: String? {
        guard let book = improvement else { return nil }
        let version = book.planVersion ?? 1
        if book.awaitingImprovement == true {
            return copy("Being improved from your last readings: ready next time you open it.", "正在根据最近的朗读改进，下次打开就能用")
        }
        guard version > 1 else { return nil }
        if let c = book.improvementChanges, c.added + c.removed > 0 {
            return copy("Version \(version): improved from your readings, \(c.added) sounds added, \(c.removed) taken out",
                        "第 \(version) 版：根据朗读改进，新增 \(c.added) 个音效，去掉 \(c.removed) 个")
        }
        return copy("Version \(version): improved from your readings", "第 \(version) 版：根据朗读改进")
    }

    /// Thanks to the families who improved the shared plan (anonymous).
    private var creditsLine: String? {
        guard let shared = improvement?.sharedImprovements, shared.families > 0 else { return nil }
        let n = shared.families
        let thanks = copy("\(n) \(n == 1 ? "family" : "families") helped make this book better", "\(n) 个家庭帮这本书变得更好")
        guard shared.version > 1 else { return thanks }
        return copy("Shared plan v\(shared.version): ", "共享方案第 \(shared.version) 版：") + thanks
    }

    /// Whether this family's own improvements were shared.
    private var mySharingLine: String? {
        guard let book = improvement, book.isbn != nil else { return nil }
        let shared = book.sharedImprovements
        if let accepted = shared?.accepted, accepted > 0 {
            return copy("Your improvements were shared with other families (\(accepted) \(accepted == 1 ? "change" : "changes")). Thank you!",
                        "你的改进已分享给其他家庭（采用了 \(accepted) 处），谢谢！")
        }
        if sharingImprovements, let pending = shared?.pending, pending > 0 {
            return copy("Your improvement goes into the shared plan once another family makes the same change.",
                        "你的改进已提交分享：另一个家庭也这么改时，就会用进共享方案")
        }
        if !sharingImprovements, (book.planVersion ?? 1) > 1 {
            return copy("Sharing is off: this book's improvements stay yours.", "分享已关闭：这本书的改进只给你自己用")
        }
        return nil
    }

    private var summaryText: String {
        let p = progress
        if p.read < p.total {
            return copy("Reading the text… \(p.read) of \(p.total) pages", "正在识别文字 \(p.read)/\(p.total) 页")
        }
        if p.understandingBook {
            return copy("Getting to know the whole book…", "正在了解整本书…")
        }
        if p.settled < p.total {
            return copy("Finding the sounds… \(p.settled) of \(p.total) pages", "正在准备音效 \(p.settled)/\(p.total) 页")
        }
        if let d = p.downloads, d.ready < d.total {
            return copy("Downloading sounds… \(d.ready) of \(d.total)", "正在下载音效 \(d.ready)/\(d.total)")
        }
        return copy("\(p.total) \(p.total == 1 ? "page" : "pages") ready · \(p.soundCount) \(p.soundCount == 1 ? "sound" : "sounds")",
                    "\(p.total) 页已就绪 · 共 \(p.soundCount) 个音效")
    }

    private var sharedCount: Int { pages.filter(\.isShared).count }

    private var attentionCount: Int {
        pages.filter { page in
            if case .failed = page.status { return true }
            return page.status == .noText
        }.count
    }

    // MARK: - Pages

    private func row(_ page: BookPage) -> some View {
        Button {
            openPage = page.number
        } label: {
            HStack(alignment: .top, spacing: 14) {
                Text("\(page.number)")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.gold)
                    .frame(width: 30, height: 30)
                    .background(Theme.numberFill, in: Circle())
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        statusIcon(page)
                        Text(statusText(page))
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Theme.text)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !uniqueSounds(page).isEmpty {
                        Text(uniqueSounds(page).map { SoundName.display($0) }.joined(separator: " · "))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    if page.canRetry {
                        Button(copy("Try again", "重试")) { onRetry(page.number) }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.gold)
                            .padding(.top, 2)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.faint)
                    .padding(.top, 8)
            }
            .padding(14)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pageRow\(page.number)")
        .accessibilityLabel(copy("Page \(page.number): ", "第 \(page.number) 页：") + statusText(page))
    }

    @ViewBuilder
    private func statusIcon(_ page: BookPage) -> some View {
        switch page.status {
        case .waiting:
            Image(systemName: "clock").foregroundStyle(Theme.faint)
        case .reading, .analyzing:
            ProgressView().controlSize(.small).tint(Theme.gold)
        case .ready:
            Image(systemName: "checkmark.circle").foregroundStyle(Theme.success)
        case .noText, .failed:
            Image(systemName: "exclamationmark.triangle").foregroundStyle(Theme.gold)
        }
    }

    private func statusText(_ page: BookPage) -> String {
        switch page.status {
        case .waiting: return copy("Waiting its turn", "排队中")
        case .reading: return copy("Reading the text…", "正在识别文字…")
        case .analyzing: return copy("Finding the sounds…", "正在准备音效…")
        case .ready:
            let count = page.cues.count
            if !page.hasWords {
                let scene = !(page.ambience ?? []).isEmpty || page.arrival != nil || !page.elements.isEmpty
                return scene
                    ? copy("No words; sounds chosen from the picture", "这一页没有字，按图配了声音")
                    : copy("No words, and nothing in the picture to hear", "这一页没有字，图里也没找到声音")
            }
            return count == 0
                ? copy("No sounds on this page", "这一页没有找到音效")
                : copy("\(count) \(count == 1 ? "sound" : "sounds") ready", "\(count) 个音效已就绪")
        case .noText:
            return copy("No words found. Keyword sounds still play here; retake it if the photo is blurry.",
                        "没找到文字。读到这页时关键词音效照常响；如果照片糊了可以重拍。")
        case .failed(let message):
            return message
        }
    }

    private func uniqueSounds(_ page: BookPage) -> [String] {
        page.soundIDs
    }

    // MARK: - Start

    private var startBar: some View {
        VStack(spacing: 10) {
            Button(action: onStart) {
                Label(copy("Start reading", "开始朗读"), systemImage: "play.fill")
            }
            .buttonStyle(GoldButtonStyle(height: 62))
            .disabled(!canStart)
            .opacity(canStart ? 1 : 0.5)
            Text(canStart && !progress.isDone
                ? copy("You can start now; later pages get ready while you read.", "可以先开始读，后面的页会边读边准备。")
                : canStart
                ? copy("Swipe or tap the arrows to turn pages as you read.", "读的时候左右滑动或点箭头翻页。")
                : copy("Page 1 is almost ready…", "第 1 页马上就好…"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(Theme.night)
    }
}

/// One page: its text with the trigger words marked, and its sounds.
struct PageDetailView: View {
    let copy: Copy
    let chinese: Bool
    let page: BookPage
    let onRetake: () -> Void
    let onRetry: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if page.text.isEmpty {
                        Text(page.fingerprint?.isEmpty == false
                            ? copy("This page comes from a plan other families shared. Its words aren't on this phone, but PageChime still knows which words start each sound.",
                                   "这一页来自其他家庭分享的方案。手机上没有它的文字，但仍然知道读到哪句该响哪个音效。")
                            : copy("No words were found on this page.", "这一页没有找到文字。"))
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.muted)
                    } else {
                        Text(highlighted)
                            .font(Theme.serif(19, weight: .regular))
                            .lineSpacing(7)
                            .foregroundStyle(Theme.ink)
                            .padding(22)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.paper, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }

                    if !pictureSounds.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(copy("From the picture", "从图里找到的"))
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                            Text(pictureSounds.map { SoundName.display($0) }.joined(separator: " · "))
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Theme.text)
                        }
                    }

                    if !page.cues.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(copy("Highlighted words start each sound", "高亮的词会触发对应音效"))
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.muted)
                            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                                ForEach(uniqueCues) { cue in
                                    chip(cue)
                                }
                            }
                        }
                    }

                    VStack(spacing: 12) {
                        if page.canRetry {
                            Button(copy("Try again", "重试"), action: onRetry)
                                .buttonStyle(OutlineButtonStyle())
                        }
                        Button(action: onRetake) {
                            Label(copy("Retake this page", "重拍这一页"), systemImage: "camera")
                        }
                        .buttonStyle(OutlineButtonStyle())
                    }
                }
                .padding(24)
            }
            .background(Theme.night)
            .navigationTitle(copy("Page \(page.number)", "第 \(page.number) 页"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(copy("Done", "完成")) { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    /// Background and drawn things that aren't set off by words.
    private var pictureSounds: [String] {
        let cued = Set(page.cues.map(\.soundID))
        var seen = Set<String>()
        return ((page.ambience ?? []) + page.elements + [page.arrival].compactMap { $0 })
            .filter { !cued.contains($0) && seen.insert($0).inserted }
    }

    private var uniqueCues: [BookPage.Cue] {
        var seen = Set<String>()
        return page.cues.filter { seen.insert($0.soundID).inserted }
    }

    private func chip(_ cue: BookPage.Cue) -> some View {
        HStack(spacing: 10) {
            Image(systemName: cue.isAmbience ? "wind" : SoundName.symbol(for: cue.type))
                .font(.system(size: 17))
                .foregroundStyle(Theme.gold)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(SoundName.display(cue.soundID))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Text(cue.isAmbience ? copy("Background", "背景声") : copy("Sound", "音效"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    /// The page as one paragraph, with each cue's trigger marked.
    private var highlighted: AttributedString {
        let separator = chinese ? "" : " "
        let flat = page.text
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: separator)
        var result = AttributedString(flat)
        for cue in page.cues {
            guard let range = result.range(of: cue.trigger, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            result[range].backgroundColor = Theme.highlight
        }
        return result
    }
}
