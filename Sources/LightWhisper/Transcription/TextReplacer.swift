import Foundation

/// A user-defined transcript correction: whenever the transcriber hears `original`,
/// the final output should say `replacement` instead. For fixing words the model
/// consistently mishears that vocabulary biasing can't catch.
struct TextReplacement: Codable, Identifiable, Equatable {
    var id = UUID()
    var original: String
    var replacement: String
}

/// Applies the user's text replacements to a transcript. Each `original` is matched as a
/// whole word or phrase, case-insensitively, so "fax max" can become "FaxMax" without
/// also rewriting the inside of longer words.
enum TextReplacer {
    private struct CompiledRule {
        let regex: NSRegularExpression
        let template: String
    }

    private static let cacheLock = NSLock()
    private static var cachedSource: [TextReplacement]?
    private static var cachedRules: [CompiledRule] = []

    static func apply(_ transcript: String, replacements: [TextReplacement]) -> String {
        guard !transcript.isEmpty, !replacements.isEmpty else { return transcript }

        let rules = compiledRules(for: replacements)
        guard !rules.isEmpty else { return transcript }

        var result = transcript
        for rule in rules {
            result = rule.regex.stringByReplacingMatches(
                in: result,
                range: NSRange(result.startIndex..., in: result),
                withTemplate: rule.template
            )
        }
        return result
    }

    private static func compiledRules(for replacements: [TextReplacement]) -> [CompiledRule] {
        cacheLock.lock()
        if let cachedSource, cachedSource == replacements {
            let rules = cachedRules
            cacheLock.unlock()
            return rules
        }
        cacheLock.unlock()

        let compiled: [CompiledRule] = replacements.compactMap { item in
            let original = item.original.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !original.isEmpty else { return nil }
            let pattern = "\\b" + NSRegularExpression.escapedPattern(for: original) + "\\b"
            guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else {
                return nil
            }
            return CompiledRule(
                regex: regex,
                template: NSRegularExpression.escapedTemplate(for: item.replacement)
            )
        }

        cacheLock.lock()
        cachedSource = replacements
        cachedRules = compiled
        cacheLock.unlock()
        return compiled
    }
}
