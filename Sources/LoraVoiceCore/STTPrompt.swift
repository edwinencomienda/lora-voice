import Foundation

/// What Lora Voice knows about the moment you start dictating, sent to AssemblyAI as the
/// `stt_prompt` hint so the transcript fits what's already on screen (names, spelling, continuing
/// a sentence).
public struct DictationContext: Sendable, Equatable {
    /// The user's topic description from Settings (the situation, not instructions).
    public var description: String?
    /// Their last few dictations this session, oldest first.
    public var recentDictations: [String]
    /// Text just before the cursor in the field they're dictating into. Nil when unreadable,
    /// turned off, or a password field.
    public var textBeforeCursor: String?

    public init(description: String? = nil, recentDictations: [String] = [], textBeforeCursor: String? = nil) {
        self.description = description
        self.recentDictations = recentDictations
        self.textBeforeCursor = textBeforeCursor
    }
}

/// Builds `config.stt_prompt` from a `DictationContext`.
///
/// Joined oldest to newest: the description, the recent dictations, then the text before the cursor
/// last, because that's what the new words continue. Plain text only, no labels or instructions:
/// the field describes the audio, it doesn't command the model.
///
/// **The cap is 6000, counted in weighted Unicode scalars (`cost`).** The server rejects more than
/// 6000 scalars with HTTP 400 (it was 4096 until at least Sept 2026; measured again Nov 2026). It
/// counts scalars, not Swift `Character`s, so an emoji sequence can be several. Under that limit,
/// text that tokenizes heavily still fails: about 3,900 emoji or 4,000 random CJK characters came back
/// HTTP 500 ("inference failed"), while 6000 characters of English, code, Arabic, or ordinary
/// Chinese passed. So scalars from U+2E80 up (CJK, emoji, symbols) count double, which keeps an
/// all-emoji or all-CJK hint at 3000 and any mix under both limits. Everything here is measured
/// with `cost` and fitted under the cap.
public enum STTPrompt {
    public static let cap = 6000
    /// The most text taken from before the cursor.
    public static let maxTextBeforeCursor = 1000
    private static let separator = "\n"

    /// The prompt to send, or nil when there's nothing (the field is then left out of the request).
    public static func text(for context: DictationContext) -> String? {
        let fields = split(for: context)
        return nonEmpty((fields.description + fields.turns + fields.prior).joined(separator: separator))
    }

    /// Use the same redaction, deduplication and shared budget for both transports.
    public static func socketFields(for context: DictationContext) -> (prompt: String?, turns: [String]) {
        let fields = split(for: context)
        return (nonEmpty((fields.description + fields.prior).joined(separator: separator)), fields.turns)
    }

    private static func split(for context: DictationContext) -> (description: [String], turns: [String], prior: [String]) {
        // Secrets (API keys, passwords, card numbers…) never leave the Mac in the hint.
        let context = redacted(context)
        let prior = context.textBeforeCursor.flatMap(nonEmpty).map { suffix($0, scalars: maxTextBeforeCursor) }
        let description = context.description.flatMap(nonEmpty)

        // Budget: the text before the cursor first (the strongest hint), then the description, then
        // as many recent dictations as still fit, newest first.
        var remaining = cap
        if let prior { remaining -= cost(prior) }
        var fittedDescription: String?
        if let description {
            let room = remaining - (prior == nil ? 0 : cost(separator))
            if room > 0 {
                fittedDescription = prefix(description, cost: room)
                remaining = room - cost(fittedDescription!)
            }
        }

        var recent: [String] = []
        for entry in dedupe(context.recentDictations.compactMap(nonEmpty), against: prior).reversed() {
            let entryCost = cost(entry) + cost(separator)
            guard entryCost <= remaining else { break }
            recent.insert(entry, at: 0)
            remaining -= entryCost
        }

        return ([fittedDescription].compactMap { $0 }, recent, [prior].compactMap { $0 })
    }

    /// The context with `SecretRedactor` applied to every part. Logs only how many were removed.
    private static func redacted(_ context: DictationContext) -> DictationContext {
        var total = 0
        func clean(_ text: String) -> String {
            let result = SecretRedactor.redact(text)
            total += result.count
            return result.text
        }
        var context = context
        context.description = context.description.map(clean)
        context.textBeforeCursor = context.textBeforeCursor.map(clean)
        context.recentDictations = context.recentDictations.map(clean)
        // Only the count is logged, never the secrets.
        if total > 0 { print("[Lora Voice] Hint: removed \(total) secret\(total == 1 ? "" : "s") before sending") }
        return context
    }

    /// Drops the newest dictations that the text before the cursor already ends with: after pasting,
    /// the field contains what was just said, so sending both would repeat it.
    private static func dedupe(_ recent: [String], against prior: String?) -> [String] {
        guard var tail = prior else { return recent }
        var kept = recent
        while let newest = kept.last, tail.hasSuffix(newest) {
            tail = String(tail.dropLast(newest.count))
            while let last = tail.last, last.isWhitespace { tail.removeLast() }
            kept.removeLast()
        }
        return kept
    }

    private static func nonEmpty(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// What a scalar counts toward `cap`: 2 from U+2E80 up (CJK, emoji, and other symbols that take
    /// more model tokens), 1 below it.
    public static func cost(_ scalar: Unicode.Scalar) -> Int {
        scalar.value >= 0x2E80 ? 2 : 1
    }

    public static func cost(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + cost($1) }
    }

    /// The longest start of `text` costing at most `budget`.
    private static func prefix(_ text: String, cost budget: Int) -> String {
        var spent = 0
        var kept = String.UnicodeScalarView()
        for scalar in text.unicodeScalars {
            spent += cost(scalar)
            if spent > budget { break }
            kept.append(scalar)
        }
        return String(kept)
    }

    private static func suffix(_ text: String, scalars count: Int) -> String {
        guard text.unicodeScalars.count > count else { return text }
        return String(String.UnicodeScalarView(text.unicodeScalars.suffix(count)))
    }
}

/// The user's last few dictations, kept in memory only (never saved), for `DictationContext`.
/// Old ones expire so a hint from an unrelated task an hour ago doesn't steer the next one.
public struct RecentDictations {
    public init() {}

    private static let capacity = 10
    private static let maxAge: TimeInterval = 30 * 60
    private var entries: [(text: String, date: Date)] = []

    public mutating func add(_ text: String, now: Date = Date()) {
        entries.append((text, now))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
    }

    /// Oldest first.
    public mutating func current(now: Date = Date()) -> [String] {
        entries.removeAll { now.timeIntervalSince($0.date) > Self.maxAge }
        return entries.map(\.text)
    }

    public mutating func removeAll() { entries.removeAll() }
}
