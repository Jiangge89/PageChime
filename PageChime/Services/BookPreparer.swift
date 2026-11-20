import UIKit

/// Prepares a photographed book: reads each photo's text on the phone, in
/// order; has the server look over the whole book once (text only); then has
/// it find each page's sounds from the page's text and a small copy of its
/// picture, a few pages at a time. Page 1 is analyzed first, so reading can
/// start while the rest of the book is still being prepared.
@MainActor
final class BookPreparer {
    private(set) var pages: [BookPage] = []
    /// The whole book, once looked over.
    private(set) var overview: BookOverview?
    /// The whole-book overview is being worked out.
    private(set) var isUnderstandingBook = false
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

    private let textRecognizer: PageTextRecognizing
    private let pageAnalyzer: PageAnalyzing?
    private let catalog: SoundCatalogProviding
    /// Small JPEGs of the pages, by page number, kept for retries.
    private var pictures: [Int: Data] = [:]
    /// Bumped when the book is closed, so late results are dropped.
    private var generation = 0

    /// Pages analyzed at the same time. The server allows 60 requests a
    /// minute per device, and live reading needs some of them.
    static let maxConcurrentAnalyses = 3
    /// Characters of the neighbouring pages sent along.
    private let contextLength = 300
    private let nextPageLength = 200

    init(textRecognizer: PageTextRecognizing, pageAnalyzer: PageAnalyzing?, catalog: SoundCatalogProviding) {
        self.textRecognizer = textRecognizer
        self.pageAnalyzer = pageAnalyzer
        self.catalog = catalog
    }

    /// Photos waiting to be read, by page number.
    typealias Work = [(number: Int, image: UIImage)]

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
        changed()
        await prepare([(number, image)], language: language)
    }

    /// Analyzes a page again whose analysis failed.
    func retry(page number: Int, language: ReadingLanguage) async {
        guard pages.indices.contains(number - 1), pages[number - 1].canRetry else { return }
        await analyze(number, language: language, generation: generation)
    }

    /// A book from the shelf, already prepared: no photos, no analysis.
    func load(pages stored: [BookPage], overview stored2: BookOverview?) {
        generation += 1
        pictures = [:]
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

    func reset() {
        generation += 1
        pages = []
        pictures = [:]
        overview = nil
        isUnderstandingBook = false
        changed()
    }

    // MARK: - Steps

    /// Reads the photos' text in order, looks over the whole book once, then
    /// analyzes a few pages at a time.
    func prepare(_ work: Work, language: ReadingLanguage) async {
        let generation = generation
        let withPictures = analyzesPictures() && pageAnalyzer != nil
        // Text recognition is quick and on the phone: one page at a time, in
        // order. The small picture for the server is made alongside.
        for (number, image) in work {
            guard generation == self.generation else { return }
            await recognize(number, image: image, language: language, withPicture: withPictures, generation: generation)
        }
        guard generation == self.generation else { return }
        if overview == nil { await understandBook(generation: generation) }

        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for (number, _) in work {
                guard generation == self.generation else { break }
                guard pages.indices.contains(number - 1), pages[number - 1].status == .waiting else { continue }
                if running == Self.maxConcurrentAnalyses {
                    await group.next()
                    running -= 1
                }
                group.addTask { await self.analyze(number, language: language, generation: generation) }
                running += 1
            }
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
                $0.status = .failed(language == .chinese ? "照片没能识别，请重拍这一页" : "The photo couldn't be read. Retake this page.")
            }
        }
    }

    /// Looks over the whole book once, so each page is analyzed knowing the
    /// story. Without it pages are still analyzed, just on their own.
    private func understandBook(generation: Int) async {
        guard let pageAnalyzer else { return }
        let texts = pages.map(\.text)
        guard texts.contains(where: { $0.count >= 3 }) else { return }
        isUnderstandingBook = true
        changed()
        let started = currentTime()
        let result = try? await pageAnalyzer.overview(of: texts)
        guard generation == self.generation else { return }
        isUnderstandingBook = false
        if let result {
            overview = BookOverview(brief: result.brief, sounds: result.sounds.filter { catalog.info(for: $0) != nil })
            onOverview?(overview!, Int(currentTime().timeIntervalSince(started) * 1000))
        }
        changed()
    }

    private func analyze(_ number: Int, language: ReadingLanguage, generation: Int) async {
        guard generation == self.generation, pages.indices.contains(number - 1) else { return }
        let text = pages[number - 1].text
        let picture = pictures[number]
        let request = PageAnalysisRequest(
            text: text,
            context: number > 1 ? String(pages[number - 2].text.suffix(contextLength)) : "",
            next: pages.indices.contains(number) ? String(pages[number].text.prefix(nextPageLength)) : "",
            overview: overview?.brief ?? "",
            pageNumber: number,
            picture: picture
        )
        update(number, generation) { $0.status = .analyzing }

        guard let pageAnalyzer else {
            update(number, generation) { $0.status = .failed("Page scanning needs the PageChime server") }
            return
        }
        let started = currentTime()
        do {
            let analysis = try await pageAnalyzer.analyzePage(request)
            // The page may have been retaken meanwhile.
            guard generation == self.generation, pages[number - 1].text == text, pictures[number] == picture else { return }
            let known = { (id: String) in self.catalog.info(for: id) != nil }
            update(number, generation) { page in
                page.cues = analysis.cues.compactMap { match in
                    guard let info = self.catalog.info(for: match.id) else { return nil }
                    return BookPage.Cue(soundID: match.id, trigger: match.trigger, isAmbience: info.isAmbience, type: info.type)
                }
                page.ambience = analysis.ambience?.filter { self.catalog.info(for: $0)?.isAmbience == true }
                page.upcoming = analysis.upcoming.filter(known)
                page.elements = analysis.elements.filter { known($0) && self.catalog.info(for: $0)?.isAmbience == false }
                page.arrival = page.hasWords ? nil : analysis.arrival.flatMap { known($0) ? $0 : nil }
                page.status = .ready
            }
            onPageReady?(pages[number - 1], Int(currentTime().timeIntervalSince(started) * 1000))
        } catch {
            guard generation == self.generation, pages[number - 1].text == text, pictures[number] == picture else { return }
            update(number, generation) {
                $0.status = .failed(language == .chinese ? "这一页的音效没能准备好" : "Couldn't find this page's sounds")
            }
            onPageFailed?(pages[number - 1], error)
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
