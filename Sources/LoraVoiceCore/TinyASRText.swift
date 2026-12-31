import Foundation

/// Turns TinyASR's word list into the text to paste.
public enum TinyASRText {
    public struct Word: Decodable, Equatable, Sendable {
        public let text: String
        /// Written with no space before it (paragraph breaks, and scripts without spaces).
        public let join: Bool?

        public init(text: String, join: Bool? = nil) {
            self.text = text
            self.join = join
        }
    }

    /// The words in one `tinyasr_file_next` result. Unreadable JSON gives no words.
    public static func words(fromJSON json: String) -> [Word] {
        (try? JSONDecoder().decode([Word].self, from: Data(json.utf8))) ?? []
    }

    public static func assemble(_ words: [Word]) -> String {
        var text = ""
        for word in words {
            if !text.isEmpty, word.join != true, text.last?.isNewline != true { text += " " }
            text += word.text
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // TinyASR ends a recording that stops mid-sentence with "...". A dictation often ends
        // that way on purpose (a phrase dropped into existing text), so leave it off.
        if text.hasSuffix("...") {
            text.removeLast(3)
            text = text.trimmingCharacters(in: .whitespaces)
        }
        return text
    }
}
