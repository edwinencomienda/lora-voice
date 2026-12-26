import Foundation

/// Select between the two final transcripts returned in one Dictation response.
/// Live preview turns are provisional and never participate in this decision.
public enum DictationRewrite {
    public enum Choice: String {
        case rewritten, original, incompleteRewrite
    }

    public static func select(original: String, rewrite: String?, failed: Bool) -> (text: String, choice: Choice) {
        let source = original.trimmingCharacters(in: .whitespacesAndNewlines)
        let edited = (rewrite ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !failed, !edited.isEmpty else { return (source, .original) }
        guard !source.isEmpty else { return (edited, .rewritten) }

        // Consume each occurrence once. A repeated word elsewhere in the
        // recording shouldn't mask an omitted phrase. Ignore case and punctuation.
        let spoken = words(source)
        var available: [Substring: Int] = [:]
        for word in words(edited) { available[word, default: 0] += 1 }
        var missing = 0
        var consecutive = 0
        for word in spoken {
            if let count = available[word], count > 0 {
                available[word] = count - 1
                consecutive = 0
            } else {
                missing += 1
                consecutive += 1
                // Catch a missing clause even in a long recording, or substantial
                // shortening spread across a shorter one. Allow small repairs.
                if consecutive >= 4 || (missing >= 4 && missing * 4 >= spoken.count) {
                    return (source, .incompleteRewrite)
                }
            }
        }
        return (edited, .rewritten)
    }

    private static let numbers: [Substring: Substring] = [
        "one": "1", "two": "2", "three": "3", "four": "4", "five": "5",
        "six": "6", "seven": "7", "eight": "8", "nine": "9", "ten": "10"
    ]

    // Normalize for comparison only. Never strip these words from the pasted text.
    private static func words(_ text: String) -> [Substring] {
        let tokens = text.lowercased().replacingOccurrences(of: "’", with: "'")
            .split { !$0.isLetter && !$0.isNumber && $0 != "'" }
        var result: [Substring] = []
        for (index, word) in tokens.enumerated() {
            if word == "um" || word == "uh" || word == "er" { continue }
            if word == "sorry", tokens[index...].starts(with: ["sorry", "i", "mean"]) { continue }
            if let digit = numbers[word] {
                if result.last == "number" { result.removeLast() }
                result.append(digit)
            } else {
                result.append(word)
            }
        }
        return result
    }
}
