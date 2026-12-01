import PhotosUI
import SwiftUI

/// The reading flow: home → book photographed → reading → the end.
struct ContentView: View {
    @StateObject private var viewModel = ReadingSessionViewModel.forLaunch()
    /// Post-reading improvement (sends readings when needed, brings back better plans).
    @StateObject private var improver = BookImprover.shared
    @State private var showImprovement = false
    @ObservedObject private var subscriptions = SubscriptionStore.shared
    @Environment(\.scenePhase) private var scenePhase
    /// This month's free whole-book scans are used up: asked before the camera.
    @State private var showFreeScansUsedUp = false
    @State private var usedUpChoice: FreeScansUsedUpView.Choice?
    @State private var showPaywall = false
    /// Why the subscription page opened by itself (after a reading).
    @State private var paywallReason: String?
    /// The next new book is analyzed from its words only.
    @State private var wordsOnlyScan = false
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

    private var copy: Copy { Copy() }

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
                improver.answer(enable: enable, retention: retention, share: share, including: viewModel.lastRecord)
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
        .sheet(isPresented: $showFreeScansUsedUp, onDismiss: followUsedUpChoice) {
            FreeScansUsedUpView(
                copy: copy, scansPerMonth: subscriptions.freeScansPerMonth, trialAvailable: subscriptions.isEligibleForTrial
            ) { usedUpChoice = $0 }
        }
        .sheet(isPresented: $showPaywall, onDismiss: { paywallReason = nil }) {
            PaywallView(copy: copy, store: subscriptions, reason: paywallReason)
        }
        .task { subscriptions.start() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await subscriptions.refresh() } }
            // Back from iPhone Settings, maybe with the microphone allowed.
            if phase == .active, viewModel.state == .permissionRequired { viewModel.retryListening() }
        }
        .onChange(of: screen) { _, newScreen in
            // Back home after a book: show what's left this month.
            if newScreen == .home { Task { await subscriptions.refresh() } }
        }
        .sheet(isPresented: $showModes, onDismiss: startPickedMode) {
            ModesView(
                copy: copy,
                onWholeBook: { pickedMode = .wholeBook },
                onCoverOnly: { pickedMode = .cover },
                onReadWithoutScanning: { pickedMode = .noBook },
                language: viewModel.language
            )
        }
        .sheet(isPresented: $showScanner) {
            DocumentScannerView { pages in handleScan(pages) }
                .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photo, matching: .images)
        // Books from the account's other devices.
        .onReceive(NotificationCenter.default.publisher(for: .shelfRestored)) { _ in viewModel.reloadShelf() }
        // Family invite links (stage G); Settings shows the sheet while it's open.
        .familyInvites(copy: copy, presents: !showSettings)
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
                    onScan: scanNewBook,
                    onReadWithoutScanning: readWithoutScanning,
                    onLanguage: { viewModel.changeLanguage($0) },
                    onSettings: { showSettings = true },
                    shelf: viewModel.shelf,
                    cover: viewModel.coverImage,
                    onOpenBook: openStoredBook,
                    onRenameBook: viewModel.renameBook,
                    onDeleteBook: deleteBook,
                    onCoverOnly: { scan(.cover) },
                    onCompareModes: { showModes = true },
                    freeScansNote: freeScansNote
                )
                .transition(.opacity)
            case .book:
                BookReadyView(
                    copy: copy,
                    chinese: viewModel.language.isCharacterBased,
                    pages: viewModel.bookPages,
                    understandingBook: viewModel.isUnderstandingBook,
                    downloads: viewModel.bookDownloads,
                    isbn: viewModel.bookISBN,
                    improvement: viewModel.shelf.first { $0.id == viewModel.openBookID },
                    sharingImprovements: improver.settings.enabled && improver.settings.share,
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
                    onPhotographPages: scanNewBook,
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
                        if viewModel.needsRetry {
                            viewModel.retryListening()
                        } else if viewModel.isPaused {
                            viewModel.resumeReading()
                        } else {
                            viewModel.pauseReading()
                        }
                    },
                    onNextPage: viewModel.nextPage,
                    onPreviousPage: viewModel.previousPage,
                    isPageLost: viewModel.isPageLost,
                    autoTurnedTo: viewModel.autoTurnedTo,
                    onPickPage: viewModel.showPage,
                    isPrediction: viewModel.isReadingGuessedSounds,
                    noKeywordsLanguage: viewModel.language.profile.hasKeywordLibrary ? nil : viewModel.language.displayName,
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
                let current = await viewModel.prepareFromCover(images)
                // Someone shared this book: it's ready page by page. Not if
                // the reader went back or opened another book meanwhile.
                if current, screen == .cover, !viewModel.bookPages.isEmpty { screen = .book }
            }
            return
        }
        screen = .book
        switch scanTarget {
        case .cover:
            break
        case .newBook:
            let wordsOnly = wordsOnlyScan
            wordsOnlyScan = false
            Task { await viewModel.prepareBook(images, wordsOnly: wordsOnly) }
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
        case .wholeBook: scanNewBook()
        case .cover: scan(.cover)
        case .noBook: readWithoutScanning()
        }
    }

    /// "Photograph every page": first, if this month's free scans are used
    /// up, the ways to go on (before photographing 30 pages for nothing).
    private func scanNewBook() {
        if subscriptions.freeScansUsedUp {
            showFreeScansUsedUp = true
        } else {
            scan(.newBook)
        }
    }

    private func followUsedUpChoice() {
        guard let choice = usedUpChoice else { return }
        usedUpChoice = nil
        switch choice {
        case .barcodeFirst, .wordsOnly:
            wordsOnlyScan = true
            scan(.newBook)
        case .coverOnly:
            scan(.cover)
        case .subscribe:
            showPaywall = true
        }
    }

    private var freeScansNote: String? {
        if subscriptions.hasPlusOnServer { return String(localized: "Subscribed: every new book with its pictures") }
        if subscriptions.tooManyDevices {
            return String(localized: "This subscription is already used on too many phones. Sign out of it on one you no longer use, or contact us.")
        }
        guard let left = subscriptions.freeScansLeft else { return nil }
        let total = subscriptions.freeScansPerMonth
        if left == 0 { return String(localized: "This month's \(total) free books are used up; back on the 1st") }
        return String(localized: "\(left) of \(total) free books left this month")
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
            let outcomes = await improver.processPending()
            // A book sent off says so on its page.
            viewModel.reloadShelf()
            // It needed improving, but this month's free improvements that
            // aren't shared are used up: the readings wait on the phone.
            if !subscriptions.hasPlusOnServer, improver.shouldOfferSubscription(after: outcomes) {
                paywallReason = String(localized: "This book needs better sounds, but this month's free improvements are used up (\(subscriptions.freeImprovementsPerBook) per book, \(subscriptions.freeImprovementsPerMonth) in all, without sharing). Your readings are kept and sent next month. Plus improves after every reading that needs it; or turn on sharing in Settings, which has no limit for books with a barcode.")
                showPaywall = true
            }
        }
    }
}

#Preview {
    ContentView()
}
