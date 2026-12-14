import Foundation

public struct BasicTranscriptProcessor {
    private static let multiDotRegex = try! NSRegularExpression(pattern: #"\.{2,}"#)
    private static let fillerRegex = try! NSRegularExpression(pattern: #"(?i)\b(um+|uh+|ah+|er+|hmm+)\b[, ]*"#)
    private static let horizontalSpaceRegex = try! NSRegularExpression(pattern: #"[\t ]+"#)
    private static let spaceBeforePunctuationRegex = try! NSRegularExpression(pattern: #"[\t ]+([,.;:!?])"#)

    // Require both a named greeting and a signed closing to avoid reformatting ordinary chat.
    private static let inlineEmail: NSRegularExpression = {
        let name = #"\p{Lu}[\p{L}’'-]*(?: \p{Lu}[\p{L}’'-]*){0,2}"#
        let greeting = #"((?:Hey|Hi|Hello|Dear) (\#(name))), "#
        let closing = #"(Thanks|Thank you|Regards|Best regards|Best|Sincerely), (\#(name))\.?"#
        return try! NSRegularExpression(pattern: "^" + greeting + "(.+[.!?]) " + closing + "$")
    }()

    /// Local cleanup after dictation: strip filler sounds and odd spacing while
    /// preserving the transcriber's casing and commas.
    public static func clean(_ transcript: String) -> String {
        var cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return cleaned }

        // Process each line separately so provider-formatted lists and paragraphs survive.
        cleaned = cleaned.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        cleaned = cleaned.components(separatedBy: "\n").map { line in
            var line = line.replacingOccurrences(of: "…", with: " ")
            line = replace(multiDotRegex, in: line, with: " ")
            line = replace(fillerRegex, in: line, with: "")
            line = replace(horizontalSpaceRegex, in: line, with: " ")
            line = replace(spaceBeforePunctuationRegex, in: line, with: "$1")
            return line.trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)

        // Fast rewrites sometimes return the entire email on one line.
        if !cleaned.contains("\n"),
           let match = inlineEmail.firstMatch(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)) {
            let text = cleaned as NSString
            let recipient = text.substring(with: match.range(at: 2))
            let sender = text.substring(with: match.range(at: 5))
            // "Thanks, John" may simply address the person we greeted.
            if recipient.split(separator: " ").first != sender.split(separator: " ").first {
                return inlineEmail.replacementString(for: match, in: cleaned, offset: 0,
                                                     template: "$1,\n\n$3\n\n$4,\n$5")
            }
        }

        // Only short, single-sentence replies get chat-style punctuation.
        guard cleaned.hasSuffix("."), !cleaned.contains("\n"),
              cleaned.split(whereSeparator: \.isWhitespace).count <= 12 else { return cleaned }

        var hasMultipleSentences = false
        cleaned.enumerateSubstrings(in: cleaned.startIndex..<cleaned.endIndex,
                                    options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            hasMultipleSentences = range.lowerBound != cleaned.startIndex
            stop = hasMultipleSentences
        }
        return hasMultipleSentences ? cleaned : removeTrailingPeriod(cleaned)
    }

    private static func replace(_ regex: NSRegularExpression, in text: String, with template: String) -> String {
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }

    public static func removeTrailingPeriod(_ transcript: String) -> String {
        var cleaned = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        while cleaned.hasSuffix(".") {
            cleaned = String(cleaned.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return cleaned
    }
}

