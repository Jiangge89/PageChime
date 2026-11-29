import NaturalLanguage
import UIKit

/// Words handed to speech recognition as hints (`contextualStrings`), so it
/// hears the book's own words: first the book's names and made-up words
/// (what recognition knows least, and what following the reading leans
/// on), then the phrases of the page being read and of the next one, then
/// the keyword library.
///
/// In Chinese the pages' phrases are left out (see `hints`).
///
/// Recognition takes its hints when it starts. On the phone it doesn't
/// restart while reading, so the whole book's names go in from the start,
/// not only the open page's.
enum RecognitionHints {
    /// Apple suggests keeping contextual strings to about a hundred.
    static let limit = 100
    /// Names and made-up words kept from the whole book.
    static let distinctiveLimit = 30

    static func hints(
        open page: BookPage?, next: BookPage?, distinctive: [String], language: ReadingLanguage
    ) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        func add(_ items: [String]) {
            for item in items {
                let trimmed = item.trimmingCharacters(in: .whitespacesAndNewlines)
                guard trimmed.count >= 2, result.count < limit, seen.insert(trimmed.lowercased()).inserted else { continue }
                result.append(trimmed)
            }
        }
        add(Array(distinctive.prefix(distinctiveLimit)))
        for page in [page, next].compactMap({ $0 }) {
            add(page.cues.map(\.trigger))
            // Measured: Chinese page phrases helped nothing and once cut a
            // recording's transcript short, so Chinese gets names and cues only.
            if language.profile.pagePhraseHints { add(phrases(in: page.text, language: language)) }
        }
        add(TriggerLibrary.contextualStrings(for: language))
        return result
    }

    // MARK: - Phrases

    /// A page's words as short phrases: clause by clause, long clauses cut
    /// into three or four words each (recognition matches hints as phrases).
    /// A phrase never ends on a little word ("…hummed a"): measured, such a
    /// hint can make recognition stop listening right after it.
    static func phrases(in text: String, language: ReadingLanguage) -> [String] {
        let clauses = text.components(separatedBy: CharacterSet(charactersIn: ".,!?;:…\"“”‘’()（），。！？；：、—\n"))
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        var result: [String] = []
        for clause in clauses {
            if language.isCharacterBased {
                var characters = Array(clause.filter { !$0.isWhitespace })
                while !characters.isEmpty {
                    var piece = Array(characters.prefix(8))
                    characters.removeFirst(piece.count)
                    // Particles go with the next piece.
                    while let last = piece.last, piece.count > 1, chineseParticles.contains(Self.folded(last)) {
                        piece.removeLast()
                        characters.insert(last, at: 0)
                        if characters.count > 8 { break }
                    }
                    if piece.count >= 2 { result.append(String(piece)) }
                }
            } else {
                var chunk: [String] = []
                func emit() {
                    while let last = chunk.last, littleWords.contains(last.lowercased()) { chunk.removeLast() }
                    if !chunk.isEmpty { result.append(chunk.joined(separator: " ")) }
                    chunk = []
                }
                for word in clause.split(whereSeparator: \.isWhitespace).map(String.init) {
                    chunk.append(word)
                    if chunk.count >= 4, !littleWords.contains(word.lowercased()) { emit() }
                }
                emit()
            }
        }
        return result
    }

    /// Words a phrase shouldn't end on.
    static let littleWords: Set<String> = [
        "a", "an", "the", "and", "or", "but", "so", "then", "to", "of", "in", "on", "at", "by", "for", "from", "with",
        "into", "onto", "up", "out", "as", "is", "was", "are", "were", "be", "his", "her", "its", "their", "my", "your",
        "our", "this", "that", "these", "those", "very", "too",
    ]
    private static let chineseParticles = Set("的了着地得和与跟把被在是也都又就一个只")

    // MARK: - Names and made-up words

    /// The book's names and made-up words, most frequent first: in English,
    /// words the spelling dictionary doesn't know and names the language
    /// tagger finds; in Chinese, names the tagger finds and words of two or
    /// more characters that recur through the book.
    static func distinctiveWords(in texts: [String], language: ReadingLanguage) -> [String] {
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        func count(_ word: String) {
            counts[word, default: 0] += 1
            if firstSeen[word] == nil { firstSeen[word] = firstSeen.count }
        }
        let checker = language.profile.spellCheckLanguage == nil ? nil : UITextChecker()
        let names = Set(texts.flatMap { taggedNames(in: $0, language: language) })
        var recurring: [String: Set<Int>] = [:]

        for (index, text) in texts.enumerated() {
            let tokenizer = NLTokenizer(unit: .word)
            tokenizer.string = text
            tokenizer.setLanguage(language.profile.nlLanguage)
            tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
                let word = String(text[range])
                guard word.count >= 2, word.contains(where: \.isLetter) else { return true }
                if names.contains(word) {
                    count(word)
                } else if let checker, word.count >= 3, isUnknown(word, checker: checker, language: language) {
                    count(word)
                } else if language.isChinese, !isCommonChinese(word) {
                    recurring[word, default: []].insert(index)
                }
                return true
            }
        }
        // Made-up Chinese names aren't in the tokenizer's dictionary and come
        // apart into single characters, so recurring pairs of characters count
        // too, joined into longer runs where they recur together ("咕噜森林").
        if language.isChinese {
            let characters = texts.map { Array($0) }
            func pair(_ text: Int, _ start: Int) -> String { String(characters[text][start...start + 1]) }
            var pairPages: [String: Set<Int>] = [:]
            for (index, text) in characters.enumerated() where text.count >= 2 {
                for start in 0..<(text.count - 1) {
                    let pair = pair(index, start)
                    guard pair.allSatisfy(\.isLetter), !pair.contains(where: { Self.functionCharacters.contains(Self.folded($0)) }),
                          !isCommonChinese(pair) else { continue }
                    pairPages[pair, default: []].insert(index)
                }
            }
            for (index, text) in characters.enumerated() where text.count >= 2 {
                var start = 0
                while start < text.count - 1 {
                    guard let pages = pairPages[pair(index, start)], pages.count >= 2 else {
                        start += 1
                        continue
                    }
                    var end = start
                    while end + 1 < text.count - 1, pairPages[pair(index, end + 1)] == pages { end += 1 }
                    recurring[String(text[start...end + 1]), default: []].formUnion(pages)
                    start = end + 2
                }
            }
        }
        // A Chinese word on several pages is probably a character or a place.
        for (word, pages) in recurring where pages.count >= 2 || (texts.count == 1 && word.count >= 3) {
            for _ in pages { count(word) }
        }
        return counts.keys.sorted {
            counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : firstSeen[$0]! < firstSeen[$1]!
        }
    }

    private static func taggedNames(in text: String, language: ReadingLanguage) -> [String] {
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = text
        tagger.setLanguage(language.profile.nlLanguage, range: text.startIndex..<text.endIndex)
        var names: [String] = []
        tagger.enumerateTags(
            in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType,
            options: [.omitPunctuation, .omitWhitespace, .joinNames]
        ) { tag, range in
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) {
                // Joined names ("Ottoline Bell") count as their words.
                names += text[range].split(whereSeparator: \.isWhitespace).map(String.init)
            }
            return true
        }
        return names
    }

    private static func isUnknown(_ word: String, checker: UITextChecker, language: ReadingLanguage) -> Bool {
        let range = NSRange(location: 0, length: (word as NSString).length)
        let misspelled = checker.rangeOfMisspelledWord(
            in: word, range: range, startingAt: 0, wrap: false, language: language.profile.spellCheckLanguage ?? "en_US"
        )
        return misspelled.location != NSNotFound
    }

    /// Everyday words that recur in any story and need no hint.
    private static let commonChinese: Set<String> = [
        "我们", "你们", "他们", "她们", "它们", "自己", "什么", "怎么", "这个", "那个", "这里", "那里", "一个", "一只",
        "没有", "可是", "但是", "因为", "所以", "然后", "就是", "还是", "已经", "看见", "知道", "起来", "出来", "下来",
        "大家", "今天", "时候", "一起", "非常", "喜欢", "妈妈", "爸爸", "小朋友", "这样", "那样", "不是", "就要", "一下",
    ]

    /// Everyday Cantonese words (folded to Simplified like the text).
    private static let commonCantonese = Set([
        "佢哋", "我哋", "你哋", "點解", "而家", "咁樣", "唔係", "係咪", "好多", "媽咪", "爹哋", "邊度", "呢度", "嗰度",
        "睇到", "見到", "出嚟", "返嚟", "起身", "一齊",
    ].map(ChineseScript.fold))

    /// Characters that make a pair a piece of grammar rather than a name
    /// (Simplified; Traditional and Cantonese text is folded first). The
    /// second line is Cantonese: he, 's, past, at, not, there's no, some…
    private static let functionCharacters = Set(
        "的了是在和也都就不很又着过吗呢吧啊呀我你他她它们这那个一到上下里进出来去说"
            + ChineseScript.fold("佢嘅咗喺唔冇啲噉嚟咁係哋嘢吖啦喎畀俾嗰咩乜")
    )

    /// One character folded to Simplified.
    private static func folded(_ character: Character) -> Character {
        ChineseScript.fold(String(character)).first ?? character
    }

    private static func isCommonChinese(_ word: String) -> Bool {
        let word = ChineseScript.fold(word)
        return word.count < 2 || commonChinese.contains(word) || commonCantonese.contains(word)
            || word.allSatisfy { functionCharacters.contains($0) }
    }
}
