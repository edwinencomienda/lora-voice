import Foundation

public struct BasicTranscriptProcessor {
    private static let multiDotRegex = try! NSRegularExpression(pattern: #"\.{2,}"#)
    private static let fillerRegex = try! NSRegularExpression(pattern: #"(?i)\b(um+|uh+|ah+|er+|hmm+)\b[, ]*"#)
    private static let horizontalSpaceRegex = try! NSRegularExpression(pattern: #"[\t ]+"#)
    private static let spaceBeforePunctuationRegex = try! NSRegularExpression(pattern: #"[\t ]+([,.;:!?])"#)

    /// Cleanup for the non-AI path: strip filler sounds and odd spacing while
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

        return removeTrailingPeriod(cleaned)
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

