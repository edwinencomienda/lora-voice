import Foundation

/// Context-aware paste (on by default): fits the dictation to the text right before the cursor,
/// the way typing would.
///
/// - **Leading space:** added when the cursor sits right after a word or punctuation ("Hello" +
///   "world" becomes "Hello world"), not after a space, a line break, or an opening bracket or quote.
/// - **Capitals:** mid-sentence (the last character before the cursor isn't `.`, `!`, `?`, or a
///   line break), the first word is lowercased unless it's a name, "I", or a vocabulary word ("I
///   think we should" + "Ship it Friday" becomes "I think we should ship it Friday"). At a sentence
///   start it's capitalized.
///
/// Uses cursor context locally. Without it, the dictation is pasted as is.
public enum ContextAwarePaste {
    /// `lowercasingFirstWord` lowercases the first word unless it looks like a name (the app passes
    /// `NameAwareCase.lowercasingFirstWord`, which needs AppKit's spell checker).
    public static func adjust(_ text: String, before: String?, lowercasingFirstWord: (String) -> String) -> String {
        guard let before, !text.isEmpty else { return text }
        var result = text

        // Rich-text editors can leave zero-width markers and nonbreaking spaces at the caret.
        // Keep visible spaces for spacing decisions and line breaks for sentence detection.
        let preceding = before.reversed().lazy.filter { $0 != "\u{200B}" && $0 != "\u{FEFF}" }
        let lastMeaningful = preceding.first { !$0.isWhitespace || $0.isNewline }
        let atSentenceStart = lastMeaningful.map { $0.isNewline || ".!?".contains($0) } ?? true

        if atSentenceStart {
            if let first = result.first, first.isLowercase {
                result = first.uppercased() + result.dropFirst()
            }
        } else if let first = lastMeaningful, !"\"“‘'([{".contains(first) {
            result = lowercasingFirstWord(result)
        }

        // A space when the cursor is right after a character that isn't a space or an opener, and
        // the dictation starts with a word (not punctuation like "," or ".").
        if let last = preceding.first, !last.isWhitespace, !"\"“‘'([{/@#-".contains(last),
           let first = result.first, first.isLetter || first.isNumber || "\"“‘'(".contains(first) {
            result = " " + result
        }
        return result
    }
}

/// Local fallback for consecutive dictations in an editor without readable cursor text.
/// Only the final character matters for spacing and capitalization.
public struct PasteContinuation {
    private let last: Character
    private let processID: Int32
    private let keyCount: UInt64
    private let clickCount: UInt32
    private let timestamp: TimeInterval

    public init(last: Character, processID: Int32, keyCount: UInt64, clickCount: UInt32, now: TimeInterval) {
        self.last = last
        self.processID = processID
        self.keyCount = keyCount
        self.clickCount = clickCount
        self.timestamp = now
    }

    public func context(processID: Int32, keyCount: UInt64, clickCount: UInt32, now: TimeInterval) -> String? {
        guard processID == self.processID, keyCount == self.keyCount, clickCount == self.clickCount,
              (0...30).contains(now - timestamp) else { return nil }
        return String(last)
    }
}
