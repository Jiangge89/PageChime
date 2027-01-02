import UIKit

/// Prepares a photographed book: reads each photo's text on the phone, in
/// order; has the server look over the whole book once (text only); then has
/// it find each page's sounds from the page's text and a small copy of its
/// picture, a few pages at a time. Pages 1 and 2 don't wait for the rest of
/// the book or its overview: they're analyzed as soon as their text is read,
/// so reading can start within seconds while the rest is still prepared.
@MainActor
final class BookPreparer {
    private(set) var pages: [BookPage] = []
    /// The whole book, once looked over.
    private(set) var overview: BookOverview?
    /// The whole-book overview is being worked out.
    private(set) var isUnderstandingBook = false
    /// From the barcode on the back cover, if it was photographed.
    private(set) var isbn: String?
    /// Another family's plan for this book, once looked up.
    private var sharedPlan: SharedBookPlan?
    private var lookedUpSharedPlan = false
    /// Called after every change to `pages` or the overview.
    var onChange: (([BookPage]) -> Void)?
    /// Called when the book has been looked over.
    var onOverview: ((BookOverview, _ analysisMs: Int) -> Void)?
    /// Called when a page's sounds are known.
    var onPageReady: ((BookPage, _ analysisMs: Int) -> Void)?
    /// Called when a page couldn't be analyzed.
    var onPageFailed: ((BookPage, Error) -> Void)?

    var currentTime: () -> Date = { Date() }
    /// Whether page pictures are sent for analysis (a setting).
    var analyzesPictures: () -> Bool = { true }
    /// The open book's id, sent with its pictures: the free plan counts a
    /// book once, however many of its pages are analyzed.
    var scanID: String?

    private let textRecognizer: PageTextRecognizing
    private let pageAnalyzer: PageAnalyzing?
    private let catalog: SoundCatalogProviding
    private let barcodeReader: BarcodeReading
    /// Small JPEGs of the pages, by page number, kept for retries.
    private var pictures: [Int: Data] = [:]
    /// Bumped when the book is closed, so late results are dropped.
    private var generation = 0

    /// Pages analyzed at the same time. The server allows 60 requests a
    /// minute per device, and live reading needs some of them.
    static let maxConcurrentAnalyses = 3
    /// Pages analyzed before the whole-book overview is back.
    static let earlyPages = 2
    /// Analyze the first pages without waiting for the overview. Off only to
    /// measure the difference.
    var startsEarlyPages = true
    /// Early pages analyzed without the overview. They're analyzed again once
    /// it's back: too late for this reading perhaps, but books are read again
    /// and again. Only the second analysis goes into the shared plan.
    private var withoutOverview: Set<Int> = []
    /// Page analyses running, and those waiting for one to finish.
    private var runningAnalyses = 0
    private var analysisWaiters: [CheckedContinuation<Void, Never>] = []
    /// Characters of the neighbouring pages sent along.
    private let contextLength = 300
    private let nextPageLength = 200

    init(
        textRecognizer: PageTextRecognizing, pageAnalyzer: PageAnalyzing?, catalog: SoundCatalogProviding,
        barcodeReader: BarcodeReading = VisionBarcodeReader()
    ) {
        self.barcodeReader = barcodeReader
        self.textRecognizer = textRecognizer
        self.pageAnalyzer = pageAnalyzer
        self.catalog = catalog
    }

    /// Photos waiting to be read, by page number.
    typealias Work = [(number: Int, image: UIImage)]

    /// Takes out photos of the ISBN barcode (they aren't pages) and
    /// remembers the ISBN.
    func separateBarcodes(_ images: [UIImage]) async -> [UIImage] {
        var pages: [UIImage] = []
        for image in images {
            if let found = await barcodeReader.isbn(in: image) {
                if isbn == nil { isbn = found }
            } else {
                pages.append(image)
            }
        }
        return pages
    }

    /// Adds photos to the end of the book; `prepare` then reads them.
    func append(_ images: [UIImage]) -> Work {
        guard !images.isEmpty else { return [] }
        let first = pages.count + 1
        pages += images.indices.map { BookPage(number: first + $0) }
        changed()
        return Array(zip(first..., images))
    }

    /// Adds photos to the end of the book and prepares them.
    func add(_ images: [UIImage], language: ReadingLanguage) async {
        await prepare(append(images), language: language)
    }

    /// Replaces one page with a new photo of it.
    func replace(page number: Int, with image: UIImage, language: ReadingLanguage) async {
        guard pages.indices.contains(number - 1) else { return }
        pages[number - 1] = BookPage(number: number)
        pictures[number] = nil
        withoutOverview.remove(number)
        changed()
        await prepare([(number, image)], language: language)
    }

    /// Analyzes a page again whose analysis failed.
    func retry(page number: Int, language: ReadingLanguage) async {
        guard pages.indices.contains(number - 1), pages[number - 1].canRetry else { return }
        await analyze(number, language: language, generation: generation)
    }

    /// A book from the shelf, already prepared: no photos, no analysis.
    func load(pages stored: [BookPage], overview stored2: BookOverview?, isbn storedISBN: String? = nil) {
        generation += 1
        pictures = [:]
        withoutOverview = []
        isbn = storedISBN
        sharedPlan = nil
        lookedUpSharedPlan = false
        overview = stored2
        isUnderstandingBook = false
        // The photos weren't kept, so a page can only be retried from its text.
        pages = stored.map { page in
            var page = page
            page.hasPicture = false
            if !page.isSettled { page.status = page.hasWords ? .failed("") : .noText }
            return page
        }
        changed()
    }

    /// A book from another family's shared plan, with only its cover
    /// photographed here: each page is known by its fingerprint and its
    /// cues by their phrases' hashes, which is enough to follow the reading.
    func loadShared(_ plan: SharedBookPlan, language: ReadingLanguage) {
        generation += 1
        pictures = [:]
        withoutOverview = []
        isbn = plan.isbn
        sharedPlan = plan
        lookedUpSharedPlan = true
        overview = plan.overview.map { BookOverview(brief: $0.brief, sounds: $0.sounds.filter { catalog.info(for: $0) != nil }) }
        let known = { (id: String) in self.catalog.info(for: id) != nil }
        pages = plan.pages.enumerated().map { index, shared in
            var page = BookPage(number: index + 1, status: .ready)
            page.fingerprint = shared.fingerprint
            page.cues = shared.cues.compactMap { cue in
                guard let info = catalog.info(for: cue.id) else { return nil }
                return BookPage.Cue(
                    soundID: cue.id, trigger: "", isAmbience: info.isAmbience, type: info.type,
                    triggerHash: cue.hash, triggerLength: cue.len
                )
            }
            page.ambience = shared.ambience?.filter { catalog.info(for: $0)?.isAmbience == true }
            page.ambienceSeconds = shared.ambienceSeconds
            page.elements = shared.elements.filter { known($0) && catalog.info(for: $0)?.isAmbience == false }
            page.arrival = shared.hasText ? nil : shared.arrival.flatMap { known($0) ? $0 : nil }
            page.upcoming = shared.upcoming.filter(known)
            page.isShared = true
            return page
        }
        changed()
    }

    func reset() {
        generation += 1
        pages = []
        pictures = [:]
        withoutOverview = []
        overview = nil
        isbn = nil
        sharedPlan = nil
        lookedUpSharedPlan = false
        isUnderstandingBook = false
        changed()
    }

    // MARK: - Steps

    /// Reads the photos' text in order, looks over the whole book once, then
    /// analyzes a few pages at a time. The first pages go ahead as soon as
    /// their text (and the next page's, sent along) is read, alongside the
    /// overview.
    func prepare(_ work: Work, language: ReadingLanguage) async {
        let generation = generation
        let withPictures = analyzesPictures() && pageAnalyzer != nil
        // Another family may have prepared this book already; the look-up
        // needs only the ISBN, so it runs while the text is read.
        let lookup = Task { await self.lookUpSharedPlan(language: language, generation: generation) }
        let early = startsEarlyPages && overview == nil && pageAnalyzer != nil ? work.prefix(Self.earlyPages).map(\.number) : []
        var earlyWork: Task<Void, Never>?
        // Text recognition is quick and on the phone: one page at a time, in
        // order. The small picture for the server is made alongside.
        for (index, (number, image)) in work.enumerated() {
            guard generation == self.generation else { return }
            await recognize(number, image: image, language: language, withPicture: withPictures, generation: generation)
            if !early.isEmpty, earlyWork == nil, index == min(early.count, work.count - 1) {
                earlyWork = Task { await self.analyzeEarly(early, language: language, generation: generation, after: lookup) }
            }
        }
        await lookup.value
        guard generation == self.generation else { return }
        applySharedPlan(to: work.map(\.number).filter { !early.contains($0) }, language: language, generation: generation)
        if overview == nil { await understandBook(language: language, generation: generation) }

        await withTaskGroup(of: Void.self) { group in
            for (number, _) in work where !early.contains(number) {
                guard generation == self.generation else { break }
                guard pages.indices.contains(number - 1), pages[number - 1].status == .waiting else { continue }
                await takeAnalysisSlot()
                group.addTask {
                    await self.analyze(number, language: language, generation: generation)
                    await self.releaseAnalysisSlot()
                }
            }
        }
        await earlyWork?.value
        await improveEarlyPages(language: language, generation: generation)
    }

    /// The first pages again, now knowing the whole book. Quietly: they stay
    /// ready meanwhile, and a failure keeps the first analysis.
    private func improveEarlyPages(language: ReadingLanguage, generation: Int) async {
        guard generation == self.generation, overview?.brief.isEmpty == false, !withoutOverview.isEmpty else { return }
        let numbers = withoutOverview.sorted()
        withoutOverview = []
        await withTaskGroup(of: Void.self) { group in
            for number in numbers {
                guard generation == self.generation, pages.indices.contains(number - 1), pages[number - 1].status == .ready,
                      !pages[number - 1].isShared else { continue }
                await takeAnalysisSlot()
                group.addTask {
                    await self.analyze(number, language: language, generation: generation, again: true)
                    await self.releaseAnalysisSlot()
                }
            }
        }
    }

    /// The first pages: from the shared plan if it has them, otherwise
    /// analyzed at once, knowing their neighbours but not yet the whole book.
    private func analyzeEarly(_ numbers: [Int], language: ReadingLanguage, generation: Int, after lookup: Task<Void, Never>) async {
        await lookup.value
        guard generation == self.generation else { return }
        applySharedPlan(to: numbers, language: language, generation: generation)
        await withTaskGroup(of: Void.self) { group in
            for number in numbers {
                guard generation == self.generation, pages.indices.contains(number - 1), pages[number - 1].status == .waiting else { continue }
                await takeAnalysisSlot()
                group.addTask {
                    await self.analyze(number, language: language, generation: generation, early: true)
                    await self.releaseAnalysisSlot()
                }
            }
        }
    }

    private func takeAnalysisSlot() async {
        if runningAnalyses < Self.maxConcurrentAnalyses {
            runningAnalyses += 1
            return
        }
        // The slot is handed over by the analysis that finishes.
        await withCheckedContinuation { analysisWaiters.append($0) }
    }

    private func releaseAnalysisSlot() {
        if analysisWaiters.isEmpty {
            runningAnalyses -= 1
        } else {
            analysisWaiters.removeFirst().resume()
        }
    }

    private func recognize(_ number: Int, image: UIImage, language: ReadingLanguage, withPicture: Bool, generation: Int) async {
        update(number, generation) { $0.status = .reading }
        async let picture: Data? = withPicture ? PagePicture.jpeg(from: image) : nil
        do {
            let text = try await textRecognizer.recognizeText(in: image, language: language)
            let jpeg = await picture
            guard generation == self.generation else { return }
            pictures[number] = jpeg
            update(number, generation) { page in
                page.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                page.hasPicture = jpeg != nil
                // A page without words is still worth analyzing for its picture.
                page.status = page.hasWords || page.hasPicture ? .waiting : .noText
            }
        } catch {
            _ = await picture
            update(number, generation) {
                $0.status = .failed(String(localized: "The photo couldn't be read. Retake this page."))
            }
        }
    }

    /// Looks over the whole book once, so each page is analyzed knowing the
    /// story. Without it pages are still analyzed, just on their own.
    private func understandBook(language: ReadingLanguage, generation: Int) async {
        guard let pageAnalyzer else { return }
        let texts = pages.map(\.text)
        guard texts.contains(where: { $0.count >= 3 }) else { return }
        isUnderstandingBook = true
        changed()
        let started = currentTime()
        let result = try? await pageAnalyzer.overview(of: texts, isbn: isbn, language: language)
        guard generation == self.generation else { return }
        isUnderstandingBook = false
        if let result {
            overview = BookOverview(brief: result.brief, sounds: result.sounds.filter { catalog.info(for: $0) != nil })
            onOverview?(overview!, Int(currentTime().timeIntervalSince(started) * 1000))
        }
        changed()
    }

    /// `early`: a first page, maybe before the overview is back. `again`: one
    /// of those, analyzed again with the overview.
    private func analyze(_ number: Int, language: ReadingLanguage, generation: Int, early: Bool = false, again: Bool = false) async {
        guard generation == self.generation, pages.indices.contains(number - 1) else { return }
        let text = pages[number - 1].text
        let picture = pictures[number]
        // Not shared until it's been analyzed knowing the book.
        let beforeOverview = early && (overview?.brief ?? "").isEmpty
        let request = PageAnalysisRequest(
            text: text,
            context: number > 1 ? String(pages[number - 2].text.suffix(contextLength)) : "",
            next: pages.indices.contains(number) ? String(pages[number].text.prefix(nextPageLength)) : "",
            overview: overview?.brief ?? "",
            pageNumber: number,
            picture: picture,
            isbn: beforeOverview ? nil : isbn,
            language: language,
            scanID: scanID
        )
        if !again { update(number, generation) { $0.status = .analyzing } }

        guard let pageAnalyzer else {
            update(number, generation) { $0.status = .failed("Page scanning needs the PageChime server") }
            return
        }
        let started = currentTime()
        do {
            let analysis = try await pageAnalyzer.analyzePage(request)
            // The page may have been retaken meanwhile.
            guard generation == self.generation, pages[number - 1].text == text, pictures[number] == picture else { return }
            if beforeOverview { withoutOverview.insert(number) } else { withoutOverview.remove(number) }
            apply(analysis, to: number, shared: false, generation: generation)
            onPageReady?(pages[number - 1], Int(currentTime().timeIntervalSince(started) * 1000))
        } catch {
            guard generation == self.generation, pages[number - 1].text == text, pictures[number] == picture else { return }
            if again { return }
            let reason: String = {
                switch error as? BackendError {
                case .dailyLimit: return String(localized: "Today's analysis on this phone is used up. Tap Try again tomorrow.")
                case .planLimit: return String(localized: "This month's analysis for your subscription is used up. Tap Try again next month.")
                default: return String(localized: "Couldn't find this page's sounds")
                }
            }()
            update(number, generation) { $0.status = .failed(reason) }
            onPageFailed?(pages[number - 1], error)
        }
    }

    private func apply(_ analysis: PageAnalysis, to number: Int, shared: Bool, generation: Int) {
        let known = { (id: String) in self.catalog.info(for: id) != nil }
        update(number, generation) { page in
            page.cues = analysis.cues.compactMap { match in
                guard let info = self.catalog.info(for: match.id) else { return nil }
                return BookPage.Cue(soundID: match.id, trigger: match.trigger, isAmbience: info.isAmbience, type: info.type)
            }
            page.ambience = analysis.ambience?.filter { self.catalog.info(for: $0)?.isAmbience == true }
            page.ambienceSeconds = analysis.ambienceSeconds
            page.upcoming = analysis.upcoming.filter(known)
            page.elements = analysis.elements.filter { known($0) && self.catalog.info(for: $0)?.isAmbience == false }
            page.arrival = page.hasWords ? nil : analysis.arrival.flatMap { known($0) ? $0 : nil }
            page.isShared = shared
            page.status = .ready
        }
    }

    /// Looks up another family's plan for this book, once.
    private func lookUpSharedPlan(language: ReadingLanguage, generation: Int) async {
        guard let isbn, let pageAnalyzer, !lookedUpSharedPlan else { return }
        lookedUpSharedPlan = true
        let plan = try? await pageAnalyzer.sharedPlan(isbn: isbn, language: language)
        guard generation == self.generation else { return }
        sharedPlan = plan
        if overview == nil, let shared = plan?.overview {
            overview = BookOverview(brief: shared.brief, sounds: shared.sounds.filter { catalog.info(for: $0) != nil })
            onOverview?(overview!, 0)
        }
    }

    /// Pages that match another family's plan for this book take it as is;
    /// the rest are analyzed (and fill the shared plan's gaps).
    private func applySharedPlan(to numbers: [Int], language: ReadingLanguage, generation: Int) {
        guard generation == self.generation, let plan = sharedPlan else { return }
        let matches = plan.match(pages, language: language)
        for number in numbers {
            guard pages.indices.contains(number - 1), pages[number - 1].status == .waiting, let shared = matches[number] else { continue }
            let analysis = plan.analysis(of: shared, text: pages[number - 1].text, language: language)
            // This photo's text should have most of the plan's phrases;
            // otherwise it's read differently, and analyzed afresh.
            guard analysis.cues.count * 2 >= shared.cues.count else { continue }
            apply(analysis, to: number, shared: true, generation: generation)
            onPageReady?(pages[number - 1], 0)
        }
    }

    private func update(_ number: Int, _ generation: Int, _ change: (inout BookPage) -> Void) {
        guard generation == self.generation, pages.indices.contains(number - 1) else { return }
        change(&pages[number - 1])
        changed()
    }

    private func changed() {
        onChange?(pages)
    }
}

/// The small copy of a page photo the server looks at: long edge 768
/// pixels, JPEG, which OpenAI reads at "low detail" (a fixed, small cost).
enum PagePicture {
    static let maxEdge: CGFloat = 768

    static func jpeg(from image: UIImage) async -> Data? {
        await Task.detached(priority: .userInitiated) { resized(image) }.value
    }

    nonisolated static func resized(_ image: UIImage) -> Data? {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(1, maxEdge / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let small = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        return small.jpegData(compressionQuality: 0.6)
    }
}
