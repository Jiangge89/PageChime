import UIKit

/// Prepares a photographed book page by page: reads each photo's text on
/// the phone, in order, and has the server find each page's sounds, a few
/// pages at a time. Page 1 is ready first, so reading can start while the
/// rest of the book is still being prepared.
@MainActor
final class BookPreparer {
    private(set) var pages: [BookPage] = []
    /// Called after every change to `pages`.
    var onChange: (([BookPage]) -> Void)?
    /// Called when a page's sounds are known.
    var onPageReady: ((BookPage, _ analysisMs: Int) -> Void)?
    /// Called when a page couldn't be analyzed.
    var onPageFailed: ((BookPage, Error) -> Void)?

    var currentTime: () -> Date = { Date() }

    private let textRecognizer: PageTextRecognizing
    private let pageAnalyzer: PageAnalyzing?
    private let catalog: SoundCatalogProviding
    /// Bumped when the book is closed, so late results are dropped.
    private var generation = 0

    /// Pages analyzed at the same time. The server allows 60 requests a
    /// minute per device, and live reading needs some of them.
    static let maxConcurrentAnalyses = 3
    /// Characters of the previous page sent along, for the story so far.
    private let contextLength = 300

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
        changed()
        await prepare([(number, image)], language: language)
    }

    /// Analyzes a page again whose analysis failed.
    func retry(page number: Int, language: ReadingLanguage) async {
        guard pages.indices.contains(number - 1), pages[number - 1].canRetry else { return }
        await analyze(number, language: language, generation: generation)
    }

    func reset() {
        generation += 1
        pages = []
        changed()
    }

    // MARK: - Steps

    /// Reads the photos' text in order, and analyzes a few pages at a time.
    func prepare(_ work: Work, language: ReadingLanguage) async {
        let generation = generation
        await withTaskGroup(of: Void.self) { group in
            var running = 0
            for (number, image) in work {
                guard generation == self.generation else { break }
                // Text recognition is quick and on the phone: one page at a
                // time, in order, so page 1 reaches the server first.
                await recognize(number, image: image, language: language, generation: generation)
                guard generation == self.generation, self.pages[number - 1].status == .waiting else { continue }
                if running == Self.maxConcurrentAnalyses {
                    await group.next()
                    running -= 1
                }
                group.addTask { await self.analyze(number, language: language, generation: generation) }
                running += 1
            }
        }
    }

    private func recognize(_ number: Int, image: UIImage, language: ReadingLanguage, generation: Int) async {
        update(number, generation) { $0.status = .reading }
        do {
            let text = try await textRecognizer.recognizeText(in: image, language: language)
            update(number, generation) { page in
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                page.text = trimmed
                page.status = trimmed.count >= 3 ? .waiting : .noText
            }
        } catch {
            update(number, generation) {
                $0.status = .failed(language == .chinese ? "照片没能识别，请重拍这一页" : "The photo couldn't be read. Retake this page.")
            }
        }
    }

    private func analyze(_ number: Int, language: ReadingLanguage, generation: Int) async {
        guard generation == self.generation, pages.indices.contains(number - 1) else { return }
        let text = pages[number - 1].text
        let context = number > 1 ? String(pages[number - 2].text.suffix(contextLength)) : ""
        update(number, generation) { $0.status = .analyzing }

        guard let pageAnalyzer else {
            update(number, generation) { $0.status = .failed("Page scanning needs the PageChime server") }
            return
        }
        let started = currentTime()
        do {
            let analysis = try await pageAnalyzer.analyzePage(text: text, context: context)
            // The page may have been retaken meanwhile.
            guard generation == self.generation, pages[number - 1].text == text else { return }
            update(number, generation) { page in
                page.cues = analysis.cues.compactMap { match in
                    guard let info = self.catalog.info(for: match.id) else { return nil }
                    return BookPage.Cue(soundID: match.id, trigger: match.trigger, isAmbience: info.isAmbience, type: info.type)
                }
                page.ambience = analysis.ambience?.filter { self.catalog.info(for: $0)?.isAmbience == true }
                page.upcoming = analysis.upcoming.filter { self.catalog.info(for: $0) != nil }
                page.status = .ready
            }
            onPageReady?(pages[number - 1], Int(currentTime().timeIntervalSince(started) * 1000))
        } catch {
            guard generation == self.generation, pages[number - 1].text == text else { return }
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
