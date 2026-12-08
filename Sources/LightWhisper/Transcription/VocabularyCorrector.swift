import Foundation

/// Applies the user's custom vocabulary to a transcript *after* recognition, rather than biasing
/// the decoder with whisper's `initial_prompt`. Prompt-based biasing dominates short clips and
/// drops their opening words (or empties the result), so the vocabulary is corrected here instead.
///
/// For each term it scans word windows of the transcript and, when a window matches the term —
/// exactly ignoring spaces and case, or within a small edit distance — rewrites it to the
/// canonical spelling. This fixes the common ways whisper mangles proper nouns: splitting them
/// ("tan stack" → "TanStack", "net link voice" → "Netlink Voice") or mis-casing them
/// ("cloudflare" → "Cloudflare"). Multi-word terms are matched first so they win over their
/// single-word pieces.
enum VocabularyCorrector {
    private struct TermEntry {
        let term: String
        let normalized: String
        let maxWindow: Int
        let hasUppercase: Bool
    }

    private struct VocabularyIndex {
        let sourceVocabulary: [String]
        let exactByNormalized: [String: TermEntry]
        let fuzzyEntries: [TermEntry]
        let maxWindow: Int
    }

    private static let cacheLock = NSLock()
    private static var cachedIndex: VocabularyIndex?

    static func correct(_ transcript: String, vocabulary: [String]) -> String {
        guard !vocabulary.isEmpty, !transcript.isEmpty else { return transcript }

        let index = indexFor(vocabulary: vocabulary)
        guard !index.exactByNormalized.isEmpty else { return transcript }

        let tokens = TranscriptTokenizer.tokens(transcript)
        let wordIndices = tokens.indices.filter { tokens[$0].isWord }
        guard !wordIndices.isEmpty else { return transcript }

        let normalizedWords = wordIndices.map { normalize(tokens[$0].text) }
        var output = ""
        output.reserveCapacity(transcript.utf8.count)
        var emittedUpTo = 0
        var window = 0

        while window < wordIndices.count {
            let largest = min(index.maxWindow, wordIndices.count - window)
            var matchedEntry: TermEntry?
            var matchedSize = 0

            // Prefer the largest exact despaced window so multi-word and split terms join
            // before a sub-word can match.
            if largest >= 1 {
                for size in stride(from: largest, through: 1, by: -1) {
                    let candidate: String
                    if size == 1 {
                        candidate = normalizedWords[window]
                    } else {
                        var joined = ""
                        for offset in 0..<size {
                            joined += normalizedWords[window + offset]
                        }
                        candidate = joined
                    }
                    if let entry = index.exactByNormalized[candidate], size <= entry.maxWindow {
                        matchedEntry = entry
                        matchedSize = size
                        break
                    }
                }
            }

            // Fuzzy (edit-distance) matching is only allowed for a single word, to catch
            // typos within it without absorbing neighboring short words.
            if matchedEntry == nil, !index.fuzzyEntries.isEmpty {
                let candidate = normalizedWords[window]
                if !candidate.isEmpty {
                    for entry in index.fuzzyEntries {
                        if matchesFuzzy(candidate, entry.normalized) {
                            matchedEntry = entry
                            matchedSize = 1
                            break
                        }
                    }
                }
            }

            if let entry = matchedEntry, matchedSize > 0 {
                let startToken = wordIndices[window]
                let endToken = wordIndices[window + matchedSize - 1]
                let original = tokens[startToken...endToken].map(\.text).joined()
                // Skip a no-op rewrite, and don't strip a sentence-initial capital from a term the
                // user defined in lowercase (e.g. "Fax" at the start of a sentence stays "Fax").
                let onlyCaseDifference = original.caseInsensitiveCompare(entry.term) == .orderedSame
                if original != entry.term && !(onlyCaseDifference && !entry.hasUppercase) {
                    while emittedUpTo < startToken {
                        output += tokens[emittedUpTo].text
                        emittedUpTo += 1
                    }
                    output += entry.term
                    emittedUpTo = endToken + 1
                }
                window += matchedSize
            } else {
                window += 1
            }
        }

        if emittedUpTo == 0 {
            return transcript
        }
        while emittedUpTo < tokens.count {
            output += tokens[emittedUpTo].text
            emittedUpTo += 1
        }
        return output
    }

    private static func indexFor(vocabulary: [String]) -> VocabularyIndex {
        cacheLock.lock()
        if let cachedIndex, cachedIndex.sourceVocabulary == vocabulary {
            cacheLock.unlock()
            return cachedIndex
        }
        cacheLock.unlock()

        let sortedTerms = vocabulary
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted { wordCount($0) > wordCount($1) }

        var exactByNormalized: [String: TermEntry] = [:]
        var fuzzyEntries: [TermEntry] = []
        var maxWindow = 0

        for term in sortedTerms {
            let normalized = normalize(term)
            guard !normalized.isEmpty else { continue }
            let termWordCount = max(1, wordCount(term))
            // Models may transcribe a term across more words than it has (e.g. "faxedge" → "fax edge",
            // "Netlink Voice" → "net link voice"), so try windows a couple words wider than the term.
            let entryMaxWindow = min(termWordCount + 2, 5)
            let entry = TermEntry(
                term: term,
                normalized: normalized,
                maxWindow: entryMaxWindow,
                hasUppercase: term.contains { $0.isUppercase }
            )
            if exactByNormalized[normalized] == nil {
                exactByNormalized[normalized] = entry
                maxWindow = max(maxWindow, entryMaxWindow)
                if normalized.count >= 5 {
                    fuzzyEntries.append(entry)
                }
            }
        }

        let built = VocabularyIndex(
            sourceVocabulary: vocabulary,
            exactByNormalized: exactByNormalized,
            fuzzyEntries: fuzzyEntries,
            maxWindow: maxWindow
        )
        cacheLock.lock()
        cachedIndex = built
        cacheLock.unlock()
        return built
    }

    private static func wordCount(_ term: String) -> Int {
        term.split(separator: " ").count
    }

    private static func normalize(_ value: String) -> String {
        String(value.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    private static func matchesFuzzy(_ candidate: String, _ target: String) -> Bool {
        let maxLength = max(candidate.count, target.count)
        // Only fuzzy-match terms long enough that a near miss is unambiguous; short words like
        // "fax" must match exactly so common English words aren't rewritten.
        guard maxLength >= 6 else { return false }
        let allowed = max(1, Int((Double(maxLength) * 0.15).rounded()))
        guard abs(candidate.count - target.count) <= allowed else { return false }
        return levenshtein(candidate, target) <= allowed
    }

    private static func levenshtein(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs)
        let b = Array(rhs)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }

        var previous = Array(0...b.count)
        var current = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            current[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + cost)
            }
            swap(&previous, &current)
        }
        return previous[b.count]
    }
}
