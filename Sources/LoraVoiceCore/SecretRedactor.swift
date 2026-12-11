import Foundation

/// Removes secrets from text before it leaves the Mac. Applied to everything in the `stt_prompt`
/// hint (`STTPrompt`): the Context description, recent dictations, and the text before the cursor,
/// which can easily hold a pasted API key, a password in a config file, or a card number.
///
/// Each match becomes `[redacted]`. Caught:
/// - **Private keys:** `-----BEGIN … PRIVATE KEY-----` blocks.
/// - **Known API key and token formats:** OpenAI/Anthropic (`sk-…`), GitHub (`ghp_…`, `github_pat_…`),
///   AWS access keys (`AKIA…`), Google (`AIza…`), Slack (`xox…-`), Stripe (`sk_live_…`, `rk_…`), JWTs,
///   and `Bearer` tokens.
/// - **Secrets in assignments:** the value after `password`, `passwd`, `pwd`, `secret`, `token`,
///   `api_key`, `access_key`, `client_secret`, and similar (`password: hunter2`, `API_KEY=abc123`),
///   and "the password is …" when the value has a digit or symbol ("is going" is left alone).
/// - **Passwords in URLs:** `https://user:password@host` keeps the user and host.
/// - **Card numbers:** 13 to 19 digits, spaced or dashed, that pass the Luhn check.
/// - **US Social Security numbers:** `123-45-6789`.
/// - **Other long random-looking strings:** 32+ characters mixing letters and digits (most keys
///   and tokens), so formats not listed above are still caught.
///
/// Ordinary words, numbers, emails, and URLs pass through untouched.
public enum SecretRedactor {
    public static let placeholder = "[redacted]"

    /// The text with secrets replaced, and how many were found (logged, never the secrets).
    public static func redact(_ text: String) -> (text: String, count: Int) {
        guard !text.isEmpty else { return (text, 0) }
        var result = text
        var count = 0

        for (regex, template) in patterns {
            let range = NSRange(location: 0, length: (result as NSString).length)
            let matches = regex.numberOfMatches(in: result, range: range)
            guard matches > 0 else { continue }
            count += matches
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }

        let cards = redactCardNumbers(result)
        return (cards.text, count + cards.count)
    }

    // MARK: - Patterns

    private static let p = placeholder
    private static let patterns: [(NSRegularExpression, String)] = [
        // Private key blocks, whole.
        (#"-----BEGIN [A-Z ]*PRIVATE KEY-----[\s\S]*?(-----END [A-Z ]*PRIVATE KEY-----|$)"#, p),
        // Known token formats.
        (#"\bsk-(?:ant-|proj-)?[A-Za-z0-9_\-]{16,}"#, p),
        (#"\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9]{20,}"#, p),
        (#"\bgithub_pat_[A-Za-z0-9_]{20,}"#, p),
        (#"\b(?:AKIA|ASIA)[0-9A-Z]{16}\b"#, p),
        (#"\bAIza[0-9A-Za-z_\-]{30,}"#, p),
        (#"\bxox[abposr]-[A-Za-z0-9\-]{10,}"#, p),
        (#"\b(?:sk|rk|pk)_(?:live|test)_[A-Za-z0-9]{16,}"#, p),
        (#"\beyJ[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}\.[A-Za-z0-9_\-]{8,}"#, p),
        (#"(?i)\bbearer\s+[A-Za-z0-9._~+/\-]{16,}=*"#, "Bearer \(p)"),
        // A password inside a URL: keep the scheme, user, and host.
        (#"(\b[a-zA-Z][a-zA-Z0-9+.\-]*://[^\s:/@]+):[^\s/@]+@"#, "$1:\(p)@"),
        // "name = value" / "name: value" for secret-sounding names.
        (#"(?i)\b((?:[a-z_\-]*)(?:password|passwd|pwd|passcode|secret|token|api[_\-\s]?key|access[_\-\s]?key|private[_\-\s]?key|client[_\-\s]?secret|auth[_\-\s]?key)\b["']?\s*[:=]\s*["']?)[^\s"',;]{4,}"#, "$1\(p)"),
        // "the password is …" only when the value looks like one (has a digit or symbol), so "the
        // password is going to expire" stays as is.
        (#"(?i)\b((?:password|passwd|passcode|pin|secret|token|api key)\s+is\s+["']?)(?=[^\s"',;]*[0-9!@#$%^&*])[^\s"',;]{4,}"#, "$1\(p)"),
        // US Social Security numbers.
        (#"\b\d{3}-\d{2}-\d{4}\b"#, p),
        // Long random-looking strings: 32+ characters with both letters and digits.
        (#"\b(?=[A-Za-z0-9_\-+/]*[0-9])(?=[A-Za-z0-9_\-+/]*[A-Za-z])[A-Za-z0-9_\-+/]{32,}={0,2}"#, p),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    // MARK: - Card numbers

    private static let cardCandidate = try! NSRegularExpression(pattern: #"\b\d(?:[ \-]?\d){12,18}\b"#)

    /// Digit runs of card length that pass the Luhn check, so phone numbers and order IDs mostly don't.
    private static func redactCardNumbers(_ text: String) -> (text: String, count: Int) {
        let ns = text as NSString
        var result = text
        var count = 0
        for match in cardCandidate.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let digits = ns.substring(with: match.range).filter(\.isNumber)
            guard (13...19).contains(digits.count), luhnValid(digits) else { continue }
            result = (result as NSString).replacingCharacters(in: match.range, with: placeholder)
            count += 1
        }
        return (result, count)
    }

    private static func luhnValid(_ digits: String) -> Bool {
        var sum = 0
        for (index, char) in digits.reversed().enumerated() {
            guard var value = char.wholeNumberValue else { return false }
            if index % 2 == 1 {
                value *= 2
                if value > 9 { value -= 9 }
            }
            sum += value
        }
        return sum % 10 == 0
    }
}
