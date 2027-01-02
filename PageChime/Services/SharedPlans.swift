import UIKit
import Vision

/// Words and hashes exactly as the server makes them (backend/src/shared.ts),
/// so a page photographed here can be matched with a shared plan that holds
/// no text, only hashes.
enum PlanHash {
    /// Words (Chinese and Japanese: characters), folded the language's way,
    /// lowercased, letters and digits only.
    static func tokens(_ text: String, _ language: ReadingLanguage) -> [String] {
        let text = language.folded(text)
        if language.isCharacterBased {
            // By code point, as the server splits them.
            return text.lowercased().unicodeScalars.filter(isLetterOrDigit).map(String.init)
        }
        return text.lowercased()
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .split(whereSeparator: { !($0.isLetter || $0.isNumber || $0 == "'") })
            .map { $0.replacingOccurrences(of: "'", with: "") }
            .filter { !$0.isEmpty }
    }

    /// \p{L} or \p{N}, as in the server's regular expressions.
    private static func isLetterOrDigit(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber:
            return true
        default:
            return false
        }
    }

    /// 32-bit FNV-1a of the UTF-8 bytes.
    static func fnv1a(_ text: String) -> UInt32 {
        var hash: UInt32 = 0x811C_9DC5
        for byte in text.utf8 {
            hash ^= UInt32(byte)
            hash = hash &* 0x0100_0193
        }
        return hash
    }

    static func gramSize(_ language: ReadingLanguage) -> Int { language.isCharacterBased ? 3 : 2 }

    /// Distinct hashes of the page's word pairs (Chinese: 3-character runs).
    static func fingerprint(_ text: String, _ language: ReadingLanguage) -> Set<UInt32> {
        let words = tokens(text, language)
        let n = gramSize(language)
        guard words.count >= n else { return [] }
        return Set((0...(words.count - n)).map { fnv1a(words[$0..<$0 + n].joined(separator: " ")) })
    }

    /// Share of the smaller fingerprint found in the other.
    static func similarity(_ a: Set<UInt32>, _ b: Set<UInt32>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    static let samePage = 0.6
}

/// A book's sound plan shared by other families (GET /v1/books/<isbn>).
struct SharedBookPlan: Decodable, Equatable {
    struct Cue: Decodable, Equatable {
        let id: String
        let hash: UInt32
        let len: Int
        let pos: Double
    }

    struct Page: Decodable, Equatable {
        let position: Int
        let fingerprint: [UInt32]
        let hasText: Bool
        let cues: [Cue]
        let ambience: [String]?
        let elements: [String]
        let arrival: String?
        let upcoming: [String]
        let matches: Int
        /// How long its background sounds play; missing in older plans.
        var ambienceSeconds: Int? = nil
    }

    struct Overview: Decodable, Equatable {
        let brief: String
        let sounds: [String]
    }

    let isbn: String
    let overview: Overview?
    let pages: [Page]
    /// Other families' improvements (SharedImprovements.swift): the plan's
    /// version, how many families improved it, this family's part, and the
    /// edits since the version asked about.
    var version: Int? = nil
    var families: Int? = nil
    var mine: Mine? = nil
    var changes: [Change]? = nil

    /// Which shared page each local page is, by page number. Pages with words
    /// match by fingerprint; a page of pictures only matches the shared
    /// picture page right after the one the page before it matched.
    func match(_ local: [BookPage], language: ReadingLanguage) -> [Int: Page] {
        matchIndices(local, language: language).mapValues { pages[$0] }
    }

    /// `match`, as indices into `pages`. A page this phone knows only by a
    /// shared fingerprint matches by that fingerprint.
    func matchIndices(_ local: [BookPage], language: ReadingLanguage) -> [Int: Int] {
        var result: [Int: Int] = [:]
        var lastMatched: Int?
        for page in local {
            if page.hasWords {
                let print = page.text.count >= 3 ? PlanHash.fingerprint(page.text, language) : Set(page.fingerprint ?? [])
                let best = pages.indices.filter { pages[$0].hasText }
                    .map { ($0, PlanHash.similarity(print, Set(pages[$0].fingerprint))) }
                    .max { $0.1 < $1.1 }
                if let best, best.1 >= PlanHash.samePage {
                    result[page.number] = best.0
                    lastMatched = best.0
                } else {
                    lastMatched = nil
                }
            } else if let previous = lastMatched, pages.indices.contains(previous + 1), !pages[previous + 1].hasText {
                result[page.number] = previous + 1
                lastMatched = previous + 1
            } else if lastMatched == nil, page.number == 1, let first = pages.first, !first.hasText {
                result[page.number] = 0
                lastMatched = 0
            } else {
                lastMatched = nil
            }
        }
        return result
    }

    /// The page's cues with their phrases found again in this photo's text.
    /// A cue whose phrase this photo's text doesn't have (read differently)
    /// is left out.
    static func cues(of page: Page, in text: String, language: ReadingLanguage) -> [LLMSoundMatch] {
        let words = PlanHash.tokens(text, language)
        return page.cues.compactMap { cue in
            guard cue.len > 0, words.count >= cue.len else { return nil }
            let starts = (0...(words.count - cue.len)).filter {
                PlanHash.fnv1a(words[$0..<$0 + cue.len].joined(separator: " ")) == cue.hash
            }
            let expected = cue.pos * Double(max(words.count - 1, 0))
            guard let start = starts.min(by: { abs(Double($0) - expected) < abs(Double($1) - expected) }) else { return nil }
            let phrase = words[start..<start + cue.len].joined(separator: language.isCharacterBased ? "" : " ")
            return LLMSoundMatch(id: cue.id, trigger: phrase)
        }
    }

    func analysis(of page: Page, text: String, language: ReadingLanguage) -> PageAnalysis {
        PageAnalysis(
            cues: Self.cues(of: page, in: text, language: language),
            ambience: page.ambience,
            ambienceSeconds: page.ambienceSeconds,
            upcoming: page.upcoming,
            elements: page.elements,
            arrival: page.arrival
        )
    }
}

/// Finds the ISBN barcode (EAN-13 starting 978 or 979) in a photo.
protocol BarcodeReading {
    func isbn(in image: UIImage) async -> String?
}

final class VisionBarcodeReader: BarcodeReading {
    func isbn(in image: UIImage) async -> String? {
        await Task.detached(priority: .userInitiated) {
            guard let cgImage = image.cgImage else { return nil }
            let request = VNDetectBarcodesRequest()
            request.symbologies = [.ean13]
            try? VNImageRequestHandler(cgImage: cgImage, options: [:]).perform([request])
            return (request.results ?? []).compactMap(\.payloadStringValue).first(where: ISBN.isValid)
        }.value
    }
}

enum ISBN {
    static func isValid(_ value: String) -> Bool {
        let digits = value.compactMap(\.wholeNumberValue)
        guard digits.count == 13, value.count == 13, value.hasPrefix("978") || value.hasPrefix("979") else { return false }
        let sum = digits.prefix(12).enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 1 : 3) }
        return (10 - sum % 10) % 10 == digits[12]
    }
}
