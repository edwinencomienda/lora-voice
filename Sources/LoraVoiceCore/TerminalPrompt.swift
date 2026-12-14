import Foundation

/// Terminals report their whole screen as the focused field's value, with the cursor always at 0,
/// so the text before the cursor is taken from the prompt line instead.
public enum TerminalPrompt {
    /// Rex may expose the caret within a screen of output. Preserve spaces before
    /// the caret and exclude any placeholder or completion drawn to its right.
    public static func rexInput(beforeCursor prefix: String) -> String {
        let line = String(prefix.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? "")
        return rexPrompt(line) ?? line
    }

    /// If the caret isn't exposed, only accept a recognizable prompt near the bottom.
    /// Don't use output from earlier turns or the status bar as unfinished input.
    public static func rexInput(fromScreen screen: String) -> String? {
        for line in screen.split(whereSeparator: \.isNewline).suffix(4).reversed() {
            if let input = rexPrompt(String(line)) { return input }
        }
        return nil
    }

    private static func rexPrompt(_ line: String) -> String? {
        let row = line.drop(while: { $0.isWhitespace || $0 == "│" })
        guard let marker = row.first, "›❯>".contains(marker) else { return nil }
        let rest = row.dropFirst()
        guard let separator = rest.first else { return "" }
        guard separator.isWhitespace else { return nil }
        let input = String(rest.dropFirst())
        return input.trimmingCharacters(in: .whitespaces) == "Ask Codex to do anything" ? "" : input
    }

    /// What's typed at the prompt: the last line holding a prompt marker ("❯ " in Claude Code, "> ",
    /// "$ ", "% "), after its last marker, without trailing spaces or box borders ("❯ hello" gives
    /// "hello"; an empty prompt gives ""). Assumes the cursor is at the end of what's typed. Nil
    /// when no prompt line is on screen.
    public static func input(fromScreen screen: String) -> String? {
        // Claude Code puts a non-breaking space after "❯"; treat it as a normal one.
        let screen = screen.replacingOccurrences(of: "\u{00A0}", with: " ")
        for line in screen.components(separatedBy: "\n").reversed() {
            let trimmed = line.trimmingCharacters(in: CharacterSet(charactersIn: " \t│|"))
            // An agent prompt: the line starts with the marker (Claude Code "❯", Codex "›", ">").
            for marker in ["❯", "›", ">"] where trimmed == marker || trimmed.hasPrefix(marker + " ") {
                return String(trimmed.dropFirst(marker.count)).trimmingCharacters(in: .whitespaces)
            }
            // A shell prompt: "user@mac ~ % git commit" or "~/app $ npm run".
            for marker in [" % ", " $ ", " # "] {
                if let range = (line + " ").range(of: marker) {
                    return String((line + " ")[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }
}
