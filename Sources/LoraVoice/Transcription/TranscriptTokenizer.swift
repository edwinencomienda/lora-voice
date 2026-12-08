import Foundation

/// Splits text into alternating word / non-word runs so transformations can rewrite words
/// while rebuilding the original spacing and punctuation verbatim. Shared by the
/// vocabulary corrector and the number/unit normalizer.
enum TranscriptTokenizer {
    static func tokens(_ text: String) -> [(isWord: Bool, text: String)] {
        var tokens: [(isWord: Bool, text: String)] = []
        var current = ""
        var currentIsWord: Bool?
        for character in text {
            let isWord = character.isLetter || character.isNumber
            if currentIsWord == nil {
                currentIsWord = isWord
            }
            if isWord == currentIsWord {
                current.append(character)
            } else {
                tokens.append((currentIsWord ?? false, current))
                current = String(character)
                currentIsWord = isWord
            }
        }
        if !current.isEmpty {
            tokens.append((currentIsWord ?? false, current))
        }
        return tokens
    }
}
