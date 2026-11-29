import SwiftUI

/// Before a story: the bookshelf, then a new book (every page is best, just
/// the cover is fastest), and at the bottom reading without photos, which
/// works least well.
struct HomeView: View {
    let copy: Copy
    let language: ReadingLanguage
    let canScan: Bool
    let onScan: () -> Void
    let onReadWithoutScanning: () -> Void
    let onLanguage: (ReadingLanguage) -> Void
    let onSettings: () -> Void
    var shelf: [StoredBook] = []
    var cover: (UUID) -> UIImage? = { _ in nil }
    var onOpenBook: (UUID) -> Void = { _ in }
    var onRenameBook: (UUID, String) -> Void = { _, _ in }
    var onDeleteBook: (UUID) -> Void = { _ in }
    var onCoverOnly: () -> Void = {}
    /// Opens the comparison of the three ways to read.
    var onCompareModes: () -> Void = {}
    /// How many free whole-book scans are left this month (nil: not known, or subscribed).
    var freeScansNote: String?
    @State private var renaming: StoredBook?
    @State private var newTitle = ""
    @State private var deleting: StoredBook?
    @AppStorage(ReadingSessionViewModel.analyzePicturesKey) private var analyzePictures = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header

                Text(copy("Which book tonight?", "今晚读哪本？"))
                    .font(Theme.serif(32, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
                    .accessibilityAddTraits(.isHeader)

                if !shelf.isEmpty { bookshelf }
                if canScan { newBook }
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) { withoutPhotos }
    }

    private var header: some View {
        HStack {
            HStack(spacing: 10) {
                Image("BrandMark")
                    .resizable()
                    .frame(width: 30, height: 30)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .accessibilityHidden(true)
                Text("PageChime")
                    .font(Theme.serif(21, weight: .semibold))
                    .foregroundStyle(Theme.text)
            }
            Spacer()
            Menu {
                Picker(copy("Reading language", "朗读语言"), selection: Binding(get: { language }, set: onLanguage)) {
                    ForEach(ReadingLanguage.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
            } label: {
                Text(language == .chinese ? "中文" : "EN")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.text)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(Theme.surface, in: Capsule())
            }
            .accessibilityLabel(copy("Reading language: English", "朗读语言：中文"))
            CircleIconButton(systemName: "gearshape", label: copy("Settings", "设置"), action: onSettings)
        }
    }

    // MARK: - A new book

    private var newBook: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy("Add a new book", "加一本新书"))
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(Theme.text)

            Button(action: onScan) {
                modeCard(
                    symbol: "book.pages",
                    title: copy("Photograph every page", "拍整本"),
                    badge: copy("Best", "效果最好"),
                    detail: copy("One photo per page. A sound for every line, and pages follow your reading.", "每页拍一张。每句都有音效，自动跟页。"),
                    note: analyzePictures
                        ? copy("Small copies of the pages go to AI for analysis and aren't kept (Settings can turn this off).",
                               "页面缩小图会发给 AI 分析，不保存（可在设置里关掉）。")
                        : nil,
                    gold: true
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("scanBook")
            if let freeScansNote {
                Text(freeScansNote)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
                    .accessibilityIdentifier("freeScansLeft")
            }

            Button(action: onCoverOnly) {
                modeCard(
                    symbol: "rectangle.portrait",
                    title: copy("Just the cover", "只拍封面"),
                    badge: copy("Fastest", "最快"),
                    detail: copy(
                        "The cover and the barcode on the back, in seconds. If another family shared this book, it's as good as every page.",
                        "拍封面和封底条码，几秒钟。有人分享过这本书，就和拍整本一样好。"
                    ),
                    note: nil,
                    gold: false
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("coverOnly")

            Button(copy("How are the three ways different?", "三种读法有什么区别？"), action: onCompareModes)
                .font(.system(size: 14))
                .foregroundStyle(Theme.gold)
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("compareModes")
        }
    }

    private func modeCard(symbol: String, title: String, badge: String, detail: String, note: String?, gold: Bool) -> some View {
        HStack(alignment: .center, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 24))
                .frame(width: 30)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.system(size: 17, weight: .bold))
                    Text(badge)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(gold ? Theme.gold : Theme.highlight)
                        .background(gold ? Theme.onGold : Theme.numberFill, in: RoundedRectangle(cornerRadius: 6))
                }
                Text(detail)
                    .font(.system(size: 13))
                    .foregroundStyle(gold ? Theme.onGold : Theme.muted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(.system(size: 12))
                        .opacity(0.75)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(gold ? Theme.onGold : Theme.text)
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(gold ? Theme.gold : Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            if !gold { RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.line, lineWidth: 1) }
        }
        .contentShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(title + ", " + badge + ". " + detail)
        .accessibilityAddTraits(.isButton)
    }

    /// Last, and said plainly to work least well.
    private var withoutPhotos: some View {
        VStack(spacing: 6) {
            if canScan {
                Button(copy("Read without photographing", "不拍书，直接读"), action: onReadWithoutScanning)
                    .buttonStyle(OutlineButtonStyle())
                    .accessibilityIdentifier("readWithoutScanning")
                Text(copy("Least effective: plays on keywords only, often a beat late", "效果最差：只按关键词响，常常慢半拍"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
                    .multilineTextAlignment(.center)
            } else {
                Button(action: onReadWithoutScanning) {
                    Label(copy("Start reading", "开始阅读"), systemImage: "book")
                }
                .buttonStyle(GoldButtonStyle(height: 62))
                .accessibilityIdentifier("readWithoutScanning")
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        // Content scrolls under it, so it needs its own background.
        .background(Theme.night)
    }

    // MARK: - Bookshelf

    private var bookshelf: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(copy("Your bookshelf", "我的书架"))
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(Theme.text)
                Spacer()
                Text(copy("\(shelf.count) \(shelf.count == 1 ? "book" : "books")", "\(shelf.count) 本"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(shelf) { book in
                        shelfBook(book)
                    }
                }
            }
        }
        .alert(copy("Rename book", "给书改名"), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(copy("Title", "书名"), text: $newTitle)
            Button(copy("Save", "保存")) {
                if let book = renaming { onRenameBook(book.id, newTitle) }
                renaming = nil
            }
            Button(copy("Cancel", "取消"), role: .cancel) { renaming = nil }
        }
        .confirmationDialog(
            copy("Remove this book from the shelf?", "从书架上删掉这本书？"),
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
            titleVisibility: .visible
        ) {
            Button(copy("Remove", "删除"), role: .destructive) {
                if let book = deleting { onDeleteBook(book.id) }
                deleting = nil
            }
        } message: {
            Text(copy("To read it with sounds again you'd photograph it again.", "删掉后要再拍一遍才能带音效读。"))
        }
    }

    private func shelfLine(_ book: StoredBook) -> (text: String, gold: Bool) {
        if book.isCoverOnly { return (copy("Cover only", "只拍了封面"), true) }
        let pages = copy("\(book.pages.count) pages", "\(book.pages.count) 页")
        // Improved from readings (BookImprover).
        if let version = book.planVersion, version > 1 {
            return (pages + " · " + copy("v\(version)", "第 \(version) 版"), true)
        }
        return (pages, false)
    }

    private func shelfBook(_ book: StoredBook) -> some View {
        let line = shelfLine(book)
        return Button {
            onOpenBook(book.id)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if let image = cover(book.id) {
                        Image(uiImage: image).resizable().scaledToFill()
                    } else {
                        ZStack {
                            Theme.surface
                            Image(systemName: "book.closed").font(.system(size: 28)).foregroundStyle(Theme.gold)
                        }
                    }
                }
                .frame(width: 106, height: 132)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                Text(book.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(line.text)
                    .font(.system(size: 11))
                    .foregroundStyle(line.gold ? Theme.gold : Theme.faint)
            }
            .frame(width: 106, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelfBook")
        .accessibilityLabel(book.title + ", " + line.text)
        .contextMenu {
            Button {
                newTitle = book.title
                renaming = book
            } label: { Label(copy("Rename", "改名"), systemImage: "pencil") }
            Button(role: .destructive) {
                deleting = book
            } label: { Label(copy("Remove", "删除"), systemImage: "trash") }
        }
    }
}
