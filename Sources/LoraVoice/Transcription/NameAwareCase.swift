import AppKit
import NaturalLanguage

/// Lowercases the first word of a dictation when it's capitalized only because it started the
/// text, for context-aware paste mid-sentence: "Sounds good" becomes "sounds good", while "Sarah",
/// "OpenAI", "I", and vocabulary words keep their capitals.
///
/// A word keeps its capital when it looks like a name: mixed or all caps (OpenAI, API), a
/// vocabulary word, a name `NLTagger` recognizes (Sarah, London), or a word the spell checker
/// doesn't know in lowercase (Figma, Vercel).
@MainActor
enum NameAwareCase {
    /// Words, including contractions ("I'm", "don't").
    private static let wordRegex = try! NSRegularExpression(pattern: #"[\p{L}\p{N}]+(?:['’][\p{L}]+)*"#)

    static func lowercasingFirstWord(_ text: String, vocabulary: [String]) -> String {
        let ns = text as NSString
        guard let match = wordRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return text }
        let word = ns.substring(with: match.range)
        guard let first = word.first, first.isUppercase else { return text }
        if word == "I" || word.hasPrefix("I'") || word.hasPrefix("I’") { return text }
        let keep = Set(vocabulary.map { $0.trimmingCharacters(in: .whitespaces) })
        guard !looksLikeName(word, range: match.range, names: recognizedNames(in: text), keep: keep) else { return text }
        return ns.replacingCharacters(in: match.range, with: first.lowercased() + word.dropFirst())
    }

    private static func looksLikeName(_ word: String, range: NSRange, names: [NSRange], keep: Set<String>) -> Bool {
        if word.dropFirst().contains(where: \.isUppercase) { return true } // OpenAI, iPhone, API
        if word.count == 1 { return false } // "A"
        if keep.contains(word) { return true }
        if names.contains(where: { NSIntersectionRange($0, range).length > 0 }) { return true }
        return !isKnownWord(word.lowercased())
    }

    /// Reused across dictations so the NER tagger isn't rebuilt on every paste.
    private static let nameTagger = NLTagger(tagSchemes: [.nameType])
    /// Cached `NSSpellChecker` answers for this launch so repeated words skip AppleSpell XPC.
    private static var knownWordCache: [String: Bool] = [:]

    /// Ranges `NLTagger` tags as a person, place, or organization. An organization that's a single
    /// everyday word doesn't count ("Nice" was tagged as one); people and places always do.
    private static func recognizedNames(in text: String) -> [NSRange] {
        nameTagger.string = text
        var ranges: [NSRange] = []
        nameTagger.enumerateTags(in: text.startIndex..<text.endIndex, unit: .word, scheme: .nameType, options: [.omitWhitespace, .omitPunctuation, .joinNames]) { tag, range in
            if let tag, [.personalName, .placeName, .organizationName].contains(tag) {
                let name = text[range]
                let everydayWord = tag == .organizationName && !name.contains(" ") && isKnownWord(name.lowercased())
                if !everydayWord { ranges.append(NSRange(range, in: text)) }
            }
            return true
        }
        return ranges
    }

    /// Whether the spell checker knows this lowercase word ("the" yes, "figma" no), in the user's
    /// languages.
    static func isKnownWord(_ word: String) -> Bool {
        if let cached = knownWordCache[word] { return cached }
        let miss = NSSpellChecker.shared.checkSpelling(of: word, startingAt: 0, language: nil, wrap: false, inSpellDocumentWithTag: 0, wordCount: nil)
        let known = miss.location == NSNotFound
        if knownWordCache.count > 4096 { knownWordCache.removeAll(keepingCapacity: true) }
        knownWordCache[word] = known
        return known
    }
}
