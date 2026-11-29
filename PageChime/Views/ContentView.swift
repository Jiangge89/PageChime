import PhotosUI
import SwiftUI

/// The reading flow: home → book photographed → reading → the end.
struct ContentView: View {
    @StateObject private var viewModel = ReadingSessionViewModel.forLaunch()
    /// Post-reading improvement (sends readings when needed, brings back better plans).
    @StateObject private var improver = BookImprover.shared
    @State private var showImprovement = false
    @State private var screen: Screen = .home
    @State private var showSettings = false
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    /// The three ways to read, compared.
    @State private var showModes = false
    /// The way to read picked in that comparison, started once it closes.
    @State private var pickedMode: ReadingMode?
    @State private var photo: PhotosPickerItem?
    /// What the photos being taken are for.
    @State private var scanTarget: ScanTarget = .newBook
    @AppStorage("hasCompletedOnboarding") private var hasCompletedOnboarding = false
    /// Onboarding opened again from Settings.
    @State private var replayingOnboarding = false

    enum Screen { case home, book, cover, reading, recap }

    enum ScanTarget: Equatable {
        case newBook
        case morePages
        case retake(page: Int)
        /// Only the cover (and the barcode on the back).
        case cover
    }

    private var copy: Copy { Copy(chinese: viewModel.language == .chinese) }

    var body: some View {
        ZStack {
            Theme.night.ignoresSafeArea()

            if !hasCompletedOnboarding || replayingOnboarding {
                OnboardingView(viewModel: viewModel, isReplay: replayingOnboarding) {
                    hasCompletedOnboarding = true
                    replayingOnboarding = false
                    screen = .home
                }
                .transition(.opacity)
            } else {
                flow
            }
        }
        .animation(.easeInOut(duration: 0.35), value: screen)
        .animation(.easeInOut(duration: 0.35), value: hasCompletedOnboarding)
        .animation(.easeInOut(duration: 0.35), value: replayingOnboarding)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel) {
                showSettings = false
                replayingOnboarding = true
            }
        }
        .sheet(isPresented: $showImprovement) {
            ImprovementSheet(copy: copy, settings: improver.settings) { enable, retention, share in
                improver.answer(enable: enable, retention: retention, share: share)
                showImprovement = false
            }
        }
        .task {
            // Readings left from before (the app closed on the summary
            // page, or offline), and plans improved since the last launch.
            await improver.processPending()
            if await improver.refreshAll() { viewModel.reloadShelf() }
        }
        .onChange(of: screen) { _, now in
            guard now == .home else { return }
            Task { if await improver.refreshAll() { viewModel.reloadShelf() } }
        }
        .sheet(isPresented: $showModes, onDismiss: startPickedMode) {
            ModesView(
                copy: copy,
                onWholeBook: { pickedMode = .wholeBook },
                onCoverOnly: { pickedMode = .cover },
                onReadWithoutScanning: { pickedMode = .noBook }
            )
        }
        .sheet(isPresented: $showScanner) {
            DocumentScannerView { pages in handleScan(pages) }
                .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photo, matching: .images)
        // Books from the account's other devices.
        .onReceive(NotificationCenter.default.publisher(for: .shelfRestored)) { _ in viewModel.reloadShelf() }
        .onChange(of: photo) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) {
                    handleScan([image])
                }
                photo = nil
            }
        }
    }

    @ViewBuilder
    private var flow: some View {
        ZStack {
            switch screen {
            case .home:
                HomeView(
                    copy: copy,
                    language: viewModel.language,
                    canScan: viewModel.canScanPages,
                    onScan: { scan(.newBook) },
                    onReadWithoutScanning: readWithoutScanning,
                    onLanguage: { viewModel.changeLanguage($0) },
                    onSettings: { showSettings = true },
                    shelf: viewModel.shelf,
                    cover: viewModel.coverImage,
                    onOpenBook: openStoredBook,
                    onRenameBook: viewModel.renameBook,
                    onDeleteBook: deleteBook,
                    onCoverOnly: { scan(.cover) },
                    onCompareModes: { showModes = true }
                )
                .transition(.opacity)
            case .book:
                BookReadyView(
                    copy: copy,
                    chinese: viewModel.language == .chinese,
                    pages: viewModel.bookPages,
                    understandingBook: viewModel.isUnderstandingBook,
                    downloads: viewModel.bookDownloads,
                    isbn: viewModel.bookISBN,
                    improvement: viewModel.shelf.first { $0.id == viewModel.openBookID },
                    onBack: backFromBook,
                    onAddPages: { scan(.morePages) },
                    onRetake: { scan(.retake(page: $0)) },
                    onRetry: { number in Task { await viewModel.retryPage(number) } },
                    onStart: startFromBook
                )
                .transition(.opacity)
            case .cover:
                CoverReadyView(
                    copy: copy,
                    state: viewModel.coverState,
                    onBack: backFromBook,
                    onPhotographPages: { scan(.newBook) },
                    onStart: {
                        viewModel.startReading()
                        screen = .reading
                    }
                )
                .transition(.opacity)
            case .reading:
                ReadingView(
                    copy: copy,
                    state: viewModel.state,
                    isPaused: viewModel.isPaused,
                    page: viewModel.page,
                    pageCount: viewModel.bookPages.count,
                    firedCueCount: viewModel.firedCueCount,
                    sceneIDs: viewModel.sceneIDs,
                    lastSound: viewModel.lastOneShot,
                    heard: viewModel.transcript,
                    soundStatus: viewModel.soundStatus,
                    notice: viewModel.notice,
                    onStop: {
                        viewModel.endStory()
                        screen = .recap
                    },
                    onPauseToggle: {
                        if viewModel.isPaused { viewModel.resumeReading() } else { viewModel.pauseReading() }
                    },
                    onNextPage: viewModel.nextPage,
                    onPreviousPage: viewModel.previousPage,
                    isPageLost: viewModel.isPageLost,
                    autoTurnedTo: viewModel.autoTurnedTo,
                    onPickPage: viewModel.showPage,
                    isPrediction: viewModel.isReadingGuessedSounds,
                    lastPlayed: viewModel.lastPlayed,
                    isBook: viewModel.openBookID != nil,
                    alternatives: { viewModel.alternatives(to: $0) },
                    onMarkWrong: viewModel.markWrong
                )
                .transition(.opacity)
            case .recap:
                RecapView(
                    copy: copy,
                    story: viewModel.story,
                    record: viewModel.lastRecord,
                    onDone: finishStory,
                    onRate: viewModel.rate,
                    onPhotographCover: viewModel.canScanPages ? photographCoverAfterReading : nil,
                    onAskImprovement: improver.shouldAsk(after: viewModel.lastRecord) ? { showImprovement = true } : nil,
                    improvementOn: improver.settings.enabled && viewModel.lastRecord?.bookID != nil
                        && viewModel.lastRecord?.mode != .noBook
                )
                .transition(.opacity)
            }
        }
    }

    // MARK: - Flow

    /// The document camera on a device, a photo picker in the simulator.
    private func scan(_ target: ScanTarget) {
        scanTarget = target
        if let photos = target == .cover ? UITestHooks.coverPhotos() : UITestHooks.bookPhotos(retaking: { if case .retake(let page) = target { return page } else { return nil } }()) {
            handleScan(photos)
            return
        }
        if DocumentScannerView.isAvailable {
            showScanner = true
        } else {
            showPhotoPicker = true
        }
    }

    private func handleScan(_ images: [UIImage]) {
        if scanTarget == .cover {
            screen = .cover
            Task {
                await viewModel.prepareFromCover(images)
                // Someone shared this book: it's ready page by page.
                if !viewModel.bookPages.isEmpty { screen = .book }
            }
            return
        }
        screen = .book
        switch scanTarget {
        case .cover:
            break
        case .newBook:
            Task { await viewModel.prepareBook(images) }
        case .morePages:
            Task { await viewModel.addPages(images) }
        case .retake(let page):
            // One photo replaces the page; any more are added to the end.
            guard let first = images.first else { return }
            Task { await viewModel.retakePage(page, with: first) }
            if images.count > 1 { Task { await viewModel.addPages(Array(images.dropFirst())) } }
        }
    }

    private func openStoredBook(_ id: UUID) {
        viewModel.openStoredBook(id)
        // A book known only by its cover opens on its guessed sounds.
        screen = viewModel.coverState != nil ? .cover : .book
        // A better plan may be waiting on the server.
        Task {
            guard await improver.refresh(id) else { return }
            viewModel.reloadShelf(reopening: id)
            // Known only by its cover until now: it has pages.
            if screen == .cover, viewModel.openBookID == id, viewModel.coverState == nil { screen = .book }
        }
    }

    private func startPickedMode() {
        guard let mode = pickedMode else { return }
        pickedMode = nil
        switch mode {
        case .wholeBook: scan(.newBook)
        case .cover: scan(.cover)
        case .noBook: readWithoutScanning()
        }
    }

    /// After reading without photos: photograph the cover so next time is better.
    private func photographCoverAfterReading() {
        viewModel.resetStory()
        screen = .home
        scan(.cover)
    }

    private func startFromBook() {
        if viewModel.isPaused {
            viewModel.resumeReading()
        } else {
            viewModel.startReading()
        }
        screen = .reading
    }

    private func readWithoutScanning() {
        viewModel.closeBook()
        viewModel.startReading()
        screen = .reading
    }

    private func backFromBook() {
        viewModel.resetStory()
        screen = .home
    }

    private func deleteBook(_ id: UUID) {
        let book = viewModel.shelf.first { $0.id == id }
        improver.bookDeleted(id, wasSent: book?.awaitingImprovement != nil || book?.planVersion != nil)
        viewModel.deleteBook(id)
    }

    private func finishStory() {
        viewModel.resetStory()
        screen = .home
        // The reading is saved with its rating: send it if it calls for it.
        Task {
            await improver.processPending()
            // A book sent off says so on its page.
            viewModel.reloadShelf()
        }
    }
}

#Preview {
    ContentView()
}
