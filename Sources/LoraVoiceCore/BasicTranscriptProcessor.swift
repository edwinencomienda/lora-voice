import Foundation

public struct BasicTranscriptProcessor {
    private static let multiDotRegex = try! NSRegularExpression(pattern: #"\.{2,}"#)
    private static let fillerRegex = try! NSRegularExpression(pattern: #"(?i)\b(um+|uh+|er+)\b[, ]*"#)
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
    /// preserving the transcriber's casing and structured punctuation.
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
            return cleanRestarts(line.trimmingCharacters(in: .whitespaces))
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

        if let list = numberedList(cleaned) { return list }
        cleaned = cleanChatCommas(cleaned)

        // Drop the final period from a single sentence regardless of word count.
        guard cleaned.hasSuffix("."), !cleaned.contains("\n") else { return cleaned }

        var hasMultipleSentences = false
        cleaned.enumerateSubstrings(in: cleaned.startIndex..<cleaned.endIndex,
                                    options: [.bySentences, .substringNotRequired]) { _, range, _, stop in
            hasMultipleSentences = range.lowerBound != cleaned.startIndex
            stop = hasMultipleSentences
        }
        return hasMultipleSentences ? cleaned : removeTrailingPeriod(cleaned)
    }

    // Only collapse a repeated phrase when a hesitation separates the copies
    // or the speaker repeats a common lead-in. Keep emphasis like "very, very".
    private static let phraseRestart = try! NSRegularExpression(pattern:
        #"(?i)\b([\p{L}’']+(?: [\p{L}’']+){1,5})(?:,? (?:yeah|like|I mean(?:,? like)?|sorry|actually),? \1\b)+"#)
    private static let repeatedLead = try! NSRegularExpression(pattern:
        #"(?i)\b(for example|I (?:think|want to|need to|mean)|we (?:need to|should)|can (?:you|we)|the|I|we|to|and)(?:,? \1\b)+(?= [\p{L}]|, )"#)
    private static let trailingFiller = try! NSRegularExpression(pattern:
        #"(?i)(?<=[\p{L}\d]),? but yeah(?=[.!]?$)"#)
    // Require a comma before the aside so "Do you know" and "people you know" survive.
    private static let youKnowAside = try! NSRegularExpression(pattern:
        #"(?i), you know(?:,(?= \S)|(?=[.!](?: |$)|$))"#)
    private static let hesitationCluster = try! NSRegularExpression(pattern:
        #"(?i), I mean,? like, (?=[\p{L}])"#)

    // "I don't mean Monday, I mean Friday" is a contrast, not a restart.
    private static let negatedContrast = try! NSRegularExpression(pattern:
        #"(?i)\b(?:not|never|no(?! wait\b)|\w+n['’]t mean) (?:on |at |for )?\w+[, ]"#)

    // Only drop a superseded value when a correction cue joins matching types.
    private static let corrections: [NSRegularExpression] = {
        let cue = #",? (?:no,? wait|sorry,? I mean|I mean|make that|scratch that),? "#
        let weekday = #"(?:Monday|Tuesday|Wednesday|Thursday|Friday|Saturday|Sunday)"#
        let time = #"(?:[01]?\d|2[0-3])(?::[0-5]\d)?(?: ?[ap]m)?"#
        return [weekday, time].map { value in
            try! NSRegularExpression(pattern:
                #"(?i)(?<![\w:.,/-])\#(value)\#(cue)(\#(value))\b(?![:/-]|[.,]\d)"#)
        }
    }()

    private static func cleanRestarts(_ text: String) -> String {
        guard text.contains(" "), !text.contains("`"), !text.contains("\""),
              !text.contains("“"), !text.contains("”") else { return text }
        var line = text
        let range = NSRange(text.startIndex..., in: text)
        if negatedContrast.firstMatch(in: text, range: range) == nil {
            for regex in corrections {
                line = replace(regex, in: line, with: "$1")
            }
        }
        line = replace(youKnowAside, in: line, with: "")
        line = replace(phraseRestart, in: line, with: "$1")
        line = replace(hesitationCluster, in: line, with: " ")
        line = replace(repeatedLead, in: line, with: "$1")
        return replace(trailingFiller, in: line, with: "")
    }

    private static let numberWords = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten"]
    private static let itemMarker: NSRegularExpression = {
        let numbers = numberWords.joined(separator: "|")
        return try! NSRegularExpression(
            pattern: #"(?i)\b(?:(?:and|then) +)?number +([1-9][0-9]*|\#(numbers))\b(?![.,][0-9])"#
        )
    }()

    /// Recover spoken labels when a fast rewrite leaves the enumeration inline.
    /// Require a boundary before the list, consecutive labels and a body for every item.
    private static func numberedList(_ text: String) -> String? {
        guard text.localizedCaseInsensitiveContains("number ") else { return nil }
        let markers = itemMarker.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard markers.count >= 2, let first = markers.first else { return nil }
        let source = text as NSString
        let intro = source.substring(to: first.range.location).trimmingCharacters(in: .whitespaces)
        if let last = intro.last, !".!?:,;\n".contains(last) { return nil }

        var lines: [String] = []
        for (index, marker) in markers.enumerated() {
            let label = source.substring(with: marker.range(at: 1)).lowercased()
            let number = Int(label) ?? numberWords.firstIndex(of: label).map { $0 + 1 }
            guard number == index + 1 else { return nil }

            let start = NSMaxRange(marker.range)
            let end = index + 1 < markers.count ? markers[index + 1].range.location : source.length
            var body = source.substring(with: NSRange(location: start, length: end - start))
            guard let separator = body.first, " ,.:;)\n".contains(separator) else { return nil }
            if ",.:;)".contains(separator) { body.removeFirst() }
            let endsLine = body.hasSuffix("\n")
            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            if body.lowercased().hasPrefix("is ") { body.removeFirst(3) }
            if index + 1 < markers.count {
                let next = source.substring(with: markers[index + 1].range).lowercased()
                if next.hasPrefix("number "), let last = body.last,
                   !".!?,:;".contains(last), !endsLine { return nil }
            }
            if body.last == "," || body.last == ";" { body.removeLast() }
            guard !body.isEmpty else { return nil }
            // Preserve acronyms, product casing and identifiers like iOS or getUser.
            let word = body.prefix(while: { $0.isLetter })
            let rest = body.dropFirst(word.count)
            if let first = word.first, first.isLowercase, !word.contains(where: { $0.isUppercase }),
               rest.isEmpty || rest == "." || rest.first.map({ " ,!?".contains($0) }) == true {
                body = first.uppercased() + body.dropFirst()
            }
            lines.append("\(index + 1). \(body)")
        }
        let lead = intro.trimmingCharacters(in: .newlines)
        return (lead.isEmpty ? "" : lead + "\n\n") + lines.joined(separator: "\n")
    }

    private static let chatOpeners: Set<String> = [
        "hi", "hey", "hello", "good morning", "good afternoon", "good evening",
        "okay", "ok", "all right", "alright", "yes", "yeah", "so yeah", "yep",
        "sure", "perfect", "awesome", "great", "nice", "cool", "sounds good",
        "thanks", "thank you", "ah", "hmm", "for example"
    ]
    private static let chatClosings: Set<String> = [
        "sir", "ma'am", "ma’am", "please", "thanks", "thank you"
    ]

    /// Only remove commas when every separator has a conversational role.
    /// An unrecognized boundary could be a list or a clause, so keep the whole reply.
    private static func cleanChatCommas(_ text: String) -> String {
        guard text.contains(", "), !text.contains("\n"),
              text.split(separator: " ", maxSplits: 10).count <= 10 else { return text }
        let body = ".!?".contains(text.last ?? " ") ? text.dropLast() : text[...]
        guard body.allSatisfy({ $0.isLetter || $0.isNumber || " ,’'-".contains($0) }),
              body.first?.isLetter == true else { return text }

        let parts = body.components(separatedBy: ", ")
        guard parts.allSatisfy({ !$0.isEmpty && !$0.contains(",") }) else { return text }
        let last = parts.count - 1
        for index in 0..<last {
            let left = parts[index].lowercased()
            let right = parts[index + 1].lowercased()
            if index + 1 == last && chatClosings.contains(right) { continue }
            if chatOpeners.contains(left) { continue }
            if index > 0 && chatClosings.contains(left) { continue }
            if let split = left.lastIndex(of: " "),
               chatOpeners.contains(String(left[..<split])),
               chatClosings.contains(String(left[left.index(after: split)...])) { continue }
            return text
        }
        return text.replacingOccurrences(of: ", ", with: " ")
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

