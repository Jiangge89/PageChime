import UIKit

/// Stand-ins for the microphone and camera so UI tests can drive the whole
/// app: a scripted reader instead of speech recognition, and rendered page
/// photos instead of the document camera. Only Debug builds launched with
/// `-ui-testing` use them.
enum UITestHooks {
    static var isActive: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-ui-testing")
        #else
        false
        #endif
    }

    private static var environment: [String: String] { ProcessInfo.processInfo.environment }

    /// What the scripted reader says. "||" marks where it stops and waits
    /// for the next start (the end of a page).
    static var speechScript: String? { isActive ? environment["UITEST_SPEECH"] : nil }

    /// Another server address, e.g. one nobody answers at, to test what the
    /// reader is told when there's no connection.
    static var backendURL: String? { isActive ? environment["UITEST_BACKEND_URL"] : nil }

    /// Text of the pages "scanned", in order, separated by "||".
    static var pageTexts: [String] {
        guard isActive, let pages = environment["UITEST_PAGES"] else { return [] }
        return pages.components(separatedBy: "||").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// The whole book as rendered photos, or the one page being retaken;
    /// nil when pages aren't scripted.
    static func bookPhotos(retaking page: Int?) -> [UIImage]? {
        // Picture files on the Mac, for the App Store screenshots (StoreScreenshots).
        if isActive, let files = environment["UITEST_PHOTOS"] {
            let photos = files.components(separatedBy: "||").compactMap(UIImage.init(contentsOfFile:))
            return page.map { [photos[min(max($0, 1), photos.count) - 1]] } ?? photos
        }
        let pages = pageTexts
        guard !pages.isEmpty else { return nil }
        if let page { return [renderPage(pages[min(max(page, 1), pages.count) - 1])] }
        // The back cover's barcode, photographed last.
        let barcode = (isActive ? environment["UITEST_ISBN"] : nil).flatMap(renderBarcode)
        return pages.map(renderPage) + [barcode].compactMap { $0 }
    }

    /// Only the cover (UITEST_COVER) and the back cover's barcode.
    static func coverPhotos() -> [UIImage]? {
        guard isActive, let cover = environment["UITEST_COVER"] else { return nil }
        let barcode = environment["UITEST_ISBN"].flatMap(renderBarcode)
        return [renderPage(cover)] + [barcode].compactMap { $0 }
    }

    /// An EAN-13 barcode (an ISBN) on a white back cover, for Vision to read.
    static func renderBarcode(_ digits: String) -> UIImage? {
        let numbers = digits.compactMap(\.wholeNumberValue)
        guard numbers.count == 13 else { return nil }
        let l = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
        let g = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
        let r = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"]
        let parity = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"][numbers[0]]
        var bits = "101"
        for (index, kind) in parity.enumerated() {
            bits += kind == "L" ? l[numbers[index + 1]] : g[numbers[index + 1]]
        }
        bits += "01010"
        for digit in numbers[7...] { bits += r[digit] }
        bits += "101"

        let module: CGFloat = 8
        let size = CGSize(width: 1240, height: 1754)
        let width = CGFloat(bits.count) * module
        let origin = CGPoint(x: (size.width - width) / 2, y: 1100)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIColor.black.setFill()
            for (index, bit) in bits.enumerated() where bit == "1" {
                context.fill(CGRect(x: origin.x + CGFloat(index) * module, y: origin.y, width: module, height: 360))
            }
            (digits as NSString).draw(
                at: CGPoint(x: origin.x + 40, y: origin.y + 380),
                withAttributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 44, weight: .regular)]
            )
        }
    }

    /// Clears saved settings (onboarding, language) for a first-launch test.
    static func resetStateIfRequested() {
        guard isActive, ProcessInfo.processInfo.arguments.contains("-ui-reset-state"),
              let id = Bundle.main.bundleIdentifier else { return }
        UserDefaults.standard.removePersistentDomain(forName: id)
        BookStore.shared.removeAll()
    }

    /// A plain book page with the text set in a large serif, for Vision to read.
    static func renderPage(_ text: String) -> UIImage {
        let size = CGSize(width: 1240, height: 1754)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 18
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont(name: "Georgia", size: 48) ?? UIFont.systemFont(ofSize: 48),
                .foregroundColor: UIColor.black,
                .paragraphStyle: style,
            ]
            (text as NSString).draw(in: CGRect(x: 100, y: 120, width: size.width - 200, height: size.height - 240), withAttributes: attributes)
        }
    }
}

/// Reads the barcodes `UITestHooks.renderBarcode` draws. The simulator has
/// no Neural Engine, so Vision's barcode reader can't run there; tests use
/// this in its place. Real photos go through `VisionBarcodeReader`.
final class RenderedBarcodeReader: BarcodeReading {
    func isbn(in image: UIImage) async -> String? {
        guard let cgImage = image.cgImage else { return nil }
        let width = cgImage.width, height = cgImage.height
        var pixels = [UInt8](repeating: 255, count: width * height)
        guard let context = CGContext(
            data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Scan rows across the image for a run of 95 equal modules.
        for row in stride(from: height / 10, to: height, by: max(height / 40, 1)) {
            let line = pixels[(row * width)..<((row + 1) * width)].map { $0 < 128 }
            guard let start = line.firstIndex(of: true), let end = line.lastIndex(of: true) else { continue }
            let module = Double(end - start + 1) / 95
            guard module >= 2 else { continue }
            let bits = (0..<95).map { line[start + Int((Double($0) + 0.5) * module)] ? "1" : "0" }.joined()
            if let digits = Self.decode(bits), ISBN.isValid(digits) { return digits }
        }
        return nil
    }

    private static func decode(_ bits: String) -> String? {
        let chars = Array(bits)
        guard String(chars[0..<3]) == "101", String(chars[45..<50]) == "01010", String(chars[92..<95]) == "101" else { return nil }
        let l = ["0001101", "0011001", "0010011", "0111101", "0100011", "0110001", "0101111", "0111011", "0110111", "0001011"]
        let g = ["0100111", "0110011", "0011011", "0100001", "0011101", "0111001", "0000101", "0010001", "0001001", "0010111"]
        let r = ["1110010", "1100110", "1101100", "1000010", "1011100", "1001110", "1010000", "1000100", "1001000", "1110100"]
        let parities = ["LLLLLL", "LLGLGG", "LLGGLG", "LLGGGL", "LGLLGG", "LGGLLG", "LGGGLL", "LGLGLG", "LGLGGL", "LGGLGL"]
        var digits: [Int] = []
        var parity = ""
        for index in 0..<6 {
            let code = String(chars[(3 + index * 7)..<(10 + index * 7)])
            if let digit = l.firstIndex(of: code) { digits.append(digit); parity += "L" }
            else if let digit = g.firstIndex(of: code) { digits.append(digit); parity += "G" }
            else { return nil }
        }
        for index in 0..<6 {
            guard let digit = r.firstIndex(of: String(chars[(50 + index * 7)..<(57 + index * 7)])) else { return nil }
            digits.append(digit)
        }
        guard let first = parities.firstIndex(of: parity) else { return nil }
        return ([first] + digits).map(String.init).joined()
    }
}

/// Reads a script aloud as if it were speech recognition: the transcript
/// grows a word (Chinese: two characters) at a time.
final class ScriptedSpeechRecognizer: SpeechRecognizing {
    private(set) var transcript = ""
    private(set) var state: ListeningState = .ready
    var onTranscriptUpdate: ((String) -> Void)?
    var onStateChange: ((ListeningState) -> Void)?
    var onNote: ((SpeechNote) -> Void)?
    var contextualStrings: [String] = []

    private struct Section {
        let tokens: [String]
        let separator: String
    }

    private let sections: [Section]
    private let interval: TimeInterval
    private var section = 0
    private var position = 0
    private var generation = 0

    /// True once every section has been read.
    var isFinished: Bool { section >= sections.count }

    init(script: String, wordsPerSecond: Double = 5) {
        sections = script.components(separatedBy: "||").map { part in
            let text = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.contains(" ") {
                return Section(tokens: text.split(whereSeparator: \.isWhitespace).map(String.init), separator: " ")
            }
            let characters = Array(text)
            let tokens = stride(from: 0, to: characters.count, by: 2).map {
                String(characters[$0..<min($0 + 2, characters.count)])
            }
            return Section(tokens: tokens, separator: "")
        }
        interval = 1 / max(wordsPerSecond, 0.5)
    }

    func requestPermissions() async -> Bool { true }

    func start(language _: ReadingLanguage) async throws {
        generation += 1
        transcript = ""
        state = .listening
        onStateChange?(.listening)
        scheduleNextWord(generation)
    }

    func stop() {
        generation += 1
        transcript = ""
        state = .ready
    }

    private func scheduleNextWord(_ expected: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + interval) { [weak self] in
            guard let self, self.generation == expected, self.section < self.sections.count else { return }
            let current = self.sections[self.section]
            guard self.position < current.tokens.count else {
                // End of this page: wait for the next start.
                self.section += 1
                self.position = 0
                return
            }
            let word = current.tokens[self.position]
            self.position += 1
            self.transcript += (self.transcript.isEmpty ? "" : current.separator) + word
            self.onTranscriptUpdate?(self.transcript)
            self.scheduleNextWord(expected)
        }
    }
}

extension ReadingSessionViewModel {
    /// The app's view model; under UI tests its microphone is a scripted reader.
    @MainActor
    static func forLaunch() -> ReadingSessionViewModel {
        let viewModel = makeForLaunch()
        viewModel.language = AppLanguage.startingReadingLanguage
        viewModel.onLanguagePicked = AppLanguage.picked
        return viewModel
    }

    @MainActor
    private static func makeForLaunch() -> ReadingSessionViewModel {
        if let script = UITestHooks.speechScript {
            return ReadingSessionViewModel(speechService: ScriptedSpeechRecognizer(script: script), barcodeReader: RenderedBarcodeReader())
        }
        if UITestHooks.isActive {
            return ReadingSessionViewModel(barcodeReader: RenderedBarcodeReader())
        }
        return ReadingSessionViewModel()
    }
}
