import SwiftUI

/// Before a story: photograph the book, or just start reading.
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
    @State private var renaming: StoredBook?
    @State private var newTitle = ""
    @State private var deleting: StoredBook?
    @AppStorage(ReadingSessionViewModel.analyzePicturesKey) private var analyzePictures = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header

                VStack(alignment: .leading, spacing: 10) {
                    Text(copy("Tonight's story", "今晚的故事"))
                        .font(.system(size: 13, weight: .semibold))
                        .tracking(1)
                        .textCase(.uppercase)
                        .foregroundStyle(Theme.gold)
                    Text(copy("Photograph the book, then read it aloud.", "先把书拍一遍，再大声读。"))
                        .font(Theme.serif(36))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 20)

                actions
                if !shelf.isEmpty { bookshelf }
                howItWorks
            }
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollBounceBehavior(.basedOnSize)
        .safeAreaInset(edge: .bottom) {
            Label(copy("Your voice is never saved. Books stay on this phone.", "你的声音不会被保存，拍过的书只存在这台手机上"), systemImage: "lock.shield")
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
                .padding(.top, 10)
                .padding(.bottom, 8)
                .frame(maxWidth: .infinity)
                // Content scrolls under it, so it needs its own background.
                .background(Theme.night)
        }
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

    @ViewBuilder
    private var actions: some View {
        VStack(spacing: 14) {
            if canScan {
                Button(action: onScan) {
                    Label(copy("Photograph the book", "拍整本书"), systemImage: "doc.viewfinder")
                }
                .buttonStyle(GoldButtonStyle(height: 62))

                Text(copy(
                    "Photograph the cover, then every page in order, one photo each, and last the barcode on the back. Sounds get ready before you read and play the moment you reach the words.",
                    "先拍封面，再按顺序把每一页各拍一张，最后拍封底的条码。音效会提前准备好，读到那句话就立刻响起。"
                ) + (analyzePictures ? copy(
                    " A small copy of each page is sent for AI analysis and not kept (you can turn this off in Settings).",
                    "页面的缩小图会发给 AI 分析，不保存（可在设置里关掉）。"
                ) : ""))
                .font(.system(size: 14))
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)

                Button(copy("Read without scanning", "不扫描，直接读"), action: onReadWithoutScanning)
                    .buttonStyle(OutlineButtonStyle())

                Button(copy("Short on time? Just photograph the cover", "没时间？只拍封面"), action: onCoverOnly)
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("coverOnly")
            } else {
                Button(action: onReadWithoutScanning) {
                    Label(copy("Start reading", "开始阅读"), systemImage: "book")
                }
                .buttonStyle(GoldButtonStyle(height: 62))
            }
        }
    }

    private var bookshelf: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(copy("Your bookshelf", "我的书架"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.muted)
            Text(copy("Read again with no photos and no waiting.", "直接再读，不用拍照，也不用等。"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.faint)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 14) {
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

    private func shelfBook(_ book: StoredBook) -> some View {
        Button {
            onOpenBook(book.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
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
                .frame(width: 108, height: 140)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                Text(book.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Text(copy("\(book.pages.count) pages", "\(book.pages.count) 页"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.faint)
            }
            .frame(width: 108, alignment: .leading)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("shelfBook")
        .accessibilityLabel(book.title + ", " + copy("\(book.pages.count) pages", "\(book.pages.count) 页"))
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

    private var howItWorks: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(copy("How it works", "怎么用"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Theme.muted)
            step(1, canScan ? copy("Photograph the book, page by page", "把书一页一页拍下来") : copy("Tap Start reading", "点「开始阅读」"))
            step(2, copy("Read aloud as you always do", "像平常一样大声朗读"))
            step(3, canScan ? copy("Pages follow your reading; read it again any time from your shelf", "页码会自动跟上；拍过的书可以从书架直接再读") : copy("Sounds follow the story", "音效会跟着故事响起"))
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surfaceLow, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(spacing: 14) {
            Text("\(number)")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Theme.gold)
                .frame(width: 28, height: 28)
                .background(Theme.numberFill, in: Circle())
            Text(text)
                .font(.system(size: 15))
                .foregroundStyle(Theme.text)
        }
        .accessibilityElement(children: .combine)
    }
}
