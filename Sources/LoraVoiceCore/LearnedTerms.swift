import Foundation

public struct RecognitionWord: Decodable {
    public let text: String?
    public let confidence: Double?
}

/// Uncommon words learned from History (names, products, jargon), sent to the speech engines as
/// key terms alongside the vocabulary so the next dictation recognizes them.
///
/// AssemblyAI's guidance is to boost only terms that are hard to transcribe: common words dilute
/// the list (and it's capped at 100). So a word is learned only when it looks like a name or term:
/// - mixed case inside the word ("FAXedge", "ConnectAI", "iPhone"), or
/// - capitalized mid-sentence and unknown to the spell checker ("Connectware", "Shadcn"),
/// and only after it shows up in at least `minDictations` different dictations, so a one-off
/// mishearing isn't learned. All-caps words (API, SDK) are skipped: they're recognized fine.
///
/// Learned terms are hints only. They never go to `VocabularyCorrector`, so a wrongly learned word
/// can nudge recognition but never rewrite what was said. Anything `SecretRedactor` flags (an API
/// key or token that was dictated or pasted) is never learned, since key terms are sent to AssemblyAI.
public enum LearnedTerms {
    public static let minDictations = 2
    public static let minLength = 3
    /// Longer "words" are almost always IDs or tokens, not names.
    public static let maxLength = 30
    /// Leaves room under the 100-term key term cap for the user's own vocabulary, which goes first.
    public static let maxTerms = 50

    /// Learned terms, most frequent first (ties: most recent first). `texts` is newest first, as
    /// History stores it. `excluding` is matched case-insensitively (vocabulary and removed words).
    public static func extract(from texts: [String], excluding: [String], isKnownWord: (String) -> Bool) -> [String] {
        var cache = Cache()
        return cache.extract(from: texts, excluding: excluding, isKnownWord: isKnownWord)
    }

    /// Confidence applies to recognized words, not positions in the rewritten text.
    /// Do not persist words removed by the rewrite or treat missing scores as failures.
    public static func uncertainTerms(in output: String, words recognized: [RecognitionWord]) -> Set<String> {
        var uncertain = Set<String>()
        for word in recognized {
            guard let score = word.confidence, score < 0.8, let text = word.text else { continue }
            for (term, _) in words(in: text) where (minLength...maxLength).contains(term.count) {
                uncertain.insert(term.lowercased())
            }
        }
        guard !uncertain.isEmpty else { return [] }
        return uncertain.intersection(words(in: output).map { $0.0.lowercased() })
    }

    private struct Analysis {
        var mentions = Set<String>()
        var candidates: [String] = []
    }

    /// Reuse analysis across history updates while the spell checker is unchanged.
    /// Only retain the current snapshot. Identical recordings still count separately.
    public struct Cache {
        // Match exact bytes because regex token boundaries can differ for canonically
        // equivalent Unicode strings.
        private var entries: [Data: Analysis] = [:]

        public init() {}

        public mutating func extract(from texts: [String], uncertain: [Set<String>] = [], excluding: [String], isKnownWord: (String) -> Bool) -> [String] {
            var next: [Data: Analysis] = [:]
            var knownCache: [String: Bool] = [:]
            func known(_ word: String) -> Bool {
                if let cached = knownCache[word] { return cached }
                let result = isKnownWord(word)
                knownCache[word] = result
                return result
            }

            var analyses = texts.map { text -> Analysis in
                let key = Data(text.utf8)
                if let existing = next[key] { return existing }
                if let cached = entries[key] {
                    next[key] = cached
                    return cached
                }
                var analysis = Analysis()
                for (word, start) in words(in: text) {
                    analysis.mentions.insert(word.lowercased())
                    if isCandidate(word, atSentenceStart: start, known: known) {
                        analysis.candidates.append(word)
                    }
                }
                next[key] = analysis
                return analysis
            }
            entries = next
            // Apply per-recording scores after the text cache: identical text can have different scores.
            for (index, blocked) in uncertain.prefix(analyses.count).enumerated() where !blocked.isEmpty {
                analyses[index].mentions.subtract(blocked)
                analyses[index].candidates.removeAll { blocked.contains($0.lowercased()) }
            }
            return rank(analyses, excluding: excluding)
        }
    }

    private static func rank(_ analyses: [Analysis], excluding: [String]) -> [String] {
        let excluded = Set(excluding.map { $0.lowercased() })
        // Per lowercased term: how many dictations, the newest one it appeared in, spellings seen.
        var dictations: [String: Int] = [:]
        var newest: [String: Int] = [:]
        var spellings: [String: [String: Int]] = [:]
        // Apply exclusions on every ranking so vocabulary edits take effect immediately.
        for analysis in analyses {
            for word in analysis.candidates {
                let key = word.lowercased()
                guard !excluded.contains(key) else { continue }
                spellings[key, default: [:]][word, default: 0] += 1
            }
        }
        // Pass 2: once a word is known to be a name, every mention counts toward how many
        // dictations it's in, including ones at a sentence start.
        for (index, analysis) in analyses.enumerated() {
            for key in analysis.mentions where spellings[key] != nil {
                dictations[key, default: 0] += 1
                if newest[key] == nil { newest[key] = index }
            }
        }

        // Key terms leave the Mac: never send anything that looks like a key or token, in any
        // spelling seen (secret patterns are case-sensitive, so the lowercased key isn't enough).
        func looksSecret(_ key: String) -> Bool {
            key.count > maxLength || (spellings[key] ?? [:]).keys.contains { SecretRedactor.redact($0).count > 0 }
        }
        return dictations
            .filter { $0.value >= minDictations && !looksSecret($0.key) }
            .sorted { a, b in a.value != b.value ? a.value > b.value : newest[a.key, default: 0] < newest[b.key, default: 0] }
            .prefix(maxTerms)
            .compactMap { key, _ in
                // The spelling used most often ("Connectware" over a stray "ConnectWare").
                spellings[key]?.max { $0.value != $1.value ? $0.value < $1.value : $0.key > $1.key }?.key
            }
    }

    public static func isCandidate(_ word: String, atSentenceStart: Bool, known: (String) -> Bool) -> Bool {
        guard word.count >= minLength, let first = word.first, first.isLetter else { return false }
        let rest = word.dropFirst()
        let hasLower = word.contains(where: \.isLowercase)
        guard hasLower else { return false } // all caps (API, SDK) or no letters
        if rest.contains(where: \.isUppercase) { return true } // FAXedge, ConnectAI, iPhone
        guard first.isUppercase, !atSentenceStart else { return false }
        return !known(word.lowercased())
    }

    private static let wordRegex = try? NSRegularExpression(pattern: #"\p{L}[\p{L}\p{N}]*"#)

    /// Words with whether each opens a sentence (start of text or line, or after . ! ? :), where a
    /// capital says nothing about whether it's a name.
    public static func words(in text: String) -> [(String, Bool)] {
        guard let regex = wordRegex else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { match in
            (ns.substring(with: match.range), isAtSentenceStart(in: ns, before: match.range.location))
        }
    }

    /// Scans backwards from `location` without copying the prefix (O(1) for ordinary words).
    private static func isAtSentenceStart(in text: NSString, before location: Int) -> Bool {
        var i = location - 1
        // Skip horizontal whitespace (space, tab, non-breaking space).
        while i >= 0 {
            let ch = text.character(at: i)
            if ch == 0x0A || ch == 0x0D { return true }
            if ch == 0x20 || ch == 0x09 || ch == 0xA0 {
                i -= 1
                continue
            }
            break
        }
        if i < 0 { return true }
        let last = text.character(at: i)
        // Sentence-ending punctuation: . ! ? :
        if last == 0x2E || last == 0x21 || last == 0x3F || last == 0x3A { return true }
        // Numbered-list marker with paren ("1) Check") at the start of a line.
        if last == 0x29 {
            var j = i - 1
            var digits = 0
            while j >= 0 {
                let ch = text.character(at: j)
                if ch >= 0x30 && ch <= 0x39 {
                    digits += 1
                    j -= 1
                } else {
                    break
                }
            }
            if digits > 0 {
                // Only horizontal whitespace (or start of text/line) may precede the digits.
                while j >= 0 {
                    let ch = text.character(at: j)
                    if ch == 0x0A || ch == 0x0D { return true }
                    if ch == 0x20 || ch == 0x09 || ch == 0xA0 {
                        j -= 1
                        continue
                    }
                    return false
                }
                return true
            }
        }
        return false
    }
}
