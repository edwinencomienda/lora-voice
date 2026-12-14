import XCTest
import LoraVoiceCore

final class SecretRedactorTests: XCTestCase {
    private func redacted(_ text: String) -> String { SecretRedactor.redact(text).text }

    func testRedactsKnownTokenFormats() {
        XCTAssertEqual(redacted("key sk-proj-abcdefghijklmnop1234"), "key [redacted]")
        XCTAssertEqual(redacted("ghp_abcdefghijklmnopqrstuvwx1234"), "[redacted]")
        XCTAssertEqual(redacted("AKIAABCDEFGHIJKLMNOP"), "[redacted]")
        XCTAssertEqual(redacted("Authorization: Bearer abcdefghijklmnop1234"), "Authorization: Bearer [redacted]")
    }

    func testRedactsAssignmentsUrlsCardsAndSSNs() {
        XCTAssertEqual(redacted("password: hunter22"), "password: [redacted]")
        XCTAssertEqual(redacted("API_KEY=abc123xyz"), "API_KEY=[redacted]")
        XCTAssertEqual(redacted("https://bob:s3cret@example.com/x"), "https://bob:[redacted]@example.com/x")
        XCTAssertEqual(redacted("card 4111 1111 1111 1111 ok"), "card [redacted] ok")
        XCTAssertEqual(redacted("ssn 123-45-6789"), "ssn [redacted]")
    }

    func testLeavesOrdinaryTextAlone() {
        let text = "The password is going to expire. Call 555-123-4567 or email bob@example.com"
        XCTAssertEqual(redacted(text), text)
        XCTAssertEqual(SecretRedactor.redact(text).count, 0)
    }
}

final class STTPromptTests: XCTestCase {
    func testOrdersDescriptionRecentThenTextBeforeCursor() {
        let context = DictationContext(description: "A developer", recentDictations: ["first", "second"], textBeforeCursor: "Hello there")
        XCTAssertEqual(STTPrompt.text(for: context), "A developer\nfirst\nsecond\nHello there")
    }

    func testRemovesSecretsFromEveryPart() {
        let context = DictationContext(
            description: "token=abcd1234",
            recentDictations: ["my key is sk-abcdefghijklmnop1234"],
            textBeforeCursor: "password: hunter22"
        )
        let prompt = STTPrompt.text(for: context) ?? ""
        XCTAssertFalse(prompt.contains("abcd1234"))
        XCTAssertFalse(prompt.contains("sk-abcdefghijklmnop1234"))
        XCTAssertFalse(prompt.contains("hunter22"))
        XCTAssertTrue(prompt.contains(SecretRedactor.placeholder))
    }

    func testDropsRecentDictationAlreadyInTheField() {
        let context = DictationContext(recentDictations: ["older", "just said"], textBeforeCursor: "Intro just said")
        XCTAssertEqual(STTPrompt.text(for: context), "older\nIntro just said")
    }

    func testStaysUnderCap() {
        let context = DictationContext(
            description: String(repeating: "a", count: 9000),
            recentDictations: [String(repeating: "b", count: 500)],
            textBeforeCursor: String(repeating: "😀", count: 3000)
        )
        let prompt = STTPrompt.text(for: context) ?? ""
        XCTAssertLessThanOrEqual(STTPrompt.cost(prompt), STTPrompt.cap)
        XCTAssertNil(STTPrompt.text(for: DictationContext()))
    }
}

final class ContextAwarePasteTests: XCTestCase {
    private func adjust(_ text: String, _ before: String?) -> String {
        ContextAwarePaste.adjust(text, before: before) { $0.prefix(1).lowercased() + $0.dropFirst() }
    }

    func testAddsSpaceAfterWordOrPunctuation() {
        XCTAssertEqual(adjust("World", "Hello."), " World")
        XCTAssertEqual(adjust("ship it", "I think we should"), " ship it")
    }

    func testNoSpaceAfterSpaceNewlineOrOpener() {
        XCTAssertEqual(adjust("Done", "Hello. "), "Done")
        XCTAssertEqual(adjust("Done", "Line\n"), "Done")
        XCTAssertEqual(adjust("note", "say ("), "note")
        XCTAssertEqual(adjust(", right", "Yes"), ", right")
    }

    func testCasing() {
        XCTAssertEqual(adjust("Ship it", "I think we should"), " ship it")
        XCTAssertEqual(adjust("sounds good", "Done."), " Sounds good")
        XCTAssertEqual(adjust("sounds good", ""), "Sounds good")
    }

    func testRichTextSentenceBoundaries() {
        XCTAssertEqual(adjust("sounds good", "Done.\u{00A0}"), "Sounds good")
        XCTAssertEqual(adjust("Sounds good", "Done.\u{200B}"), " Sounds good")
        XCTAssertEqual(adjust("sounds good", "Done.\u{202F}\u{FEFF}"), "Sounds good")
        XCTAssertEqual(adjust("Sounds good", "I think\u{00A0}"), "sounds good")
        XCTAssertEqual(adjust("sounds good", "Next line\r\n"), "Sounds good")
    }

    func testRexPromptSpacingAndCase() {
        func paste(_ prefix: String) -> String {
            adjust("Awesome", TerminalPrompt.rexInput(beforeCursor: prefix))
        }
        XCTAssertEqual(paste("Old output\n› "), "Awesome")
        XCTAssertEqual(paste("› This is"), " awesome")
        XCTAssertEqual(paste("› This is "), "awesome")
        XCTAssertEqual(paste("› Done."), " Awesome")
        XCTAssertEqual(paste("› Done. "), "Awesome")
        XCTAssertEqual(paste("› First line\n  still typing"), " awesome")
        XCTAssertEqual(TerminalPrompt.rexInput(fromScreen: "› Ask Codex to do anything\n\n  status"), "")
        XCTAssertEqual(TerminalPrompt.rexInput(fromScreen: "› This is \n\n  status"), "This is ")
        XCTAssertNil(TerminalPrompt.rexInput(fromScreen: "old output\n  status"))
    }

    func testConsecutiveEditorDictations() {
        var previous: PasteContinuation?
        var output = ""
        for phrase in ["Do you think you can help me?", "On this one?", "Perfect. Thank you.", "I'm already here.", "Do you think it's great?"] {
            let before = previous?.context(processID: 1, keyCount: 2, clickCount: 3, now: 5)
            let pasted = adjust(BasicTranscriptProcessor.clean(phrase), before)
            output += pasted
            previous = PasteContinuation(last: pasted.last!, processID: 1, keyCount: 2, clickCount: 3, now: 0)
        }
        XCTAssertEqual(output, "Do you think you can help me? On this one? Perfect. Thank you. I'm already here do you think it's great?")
        XCTAssertNil(previous?.context(processID: 2, keyCount: 2, clickCount: 3, now: 5))
        XCTAssertNil(previous?.context(processID: 1, keyCount: 3, clickCount: 3, now: 5))
        XCTAssertNil(previous?.context(processID: 1, keyCount: 2, clickCount: 4, now: 5))
        XCTAssertNil(previous?.context(processID: 1, keyCount: 2, clickCount: 3, now: 31))
    }

    func testUnreadableFieldPastesAsIs() {
        XCTAssertEqual(adjust("Ship it", nil), "Ship it")
        XCTAssertEqual(adjust("Awesome. Thank you so much.", nil), "Awesome. Thank you so much.")
    }
}

final class TerminalPromptTests: XCTestCase {
    func testReadsAgentAndShellPrompts() {
        XCTAssertEqual(TerminalPrompt.input(fromScreen: "output\n│ ❯\u{00A0}fix the bug │\n"), "fix the bug")
        XCTAssertEqual(TerminalPrompt.input(fromScreen: "user@mac ~ % git commit"), "git commit")
        XCTAssertEqual(TerminalPrompt.input(fromScreen: "> "), "")
        XCTAssertNil(TerminalPrompt.input(fromScreen: "just some text"))
    }
}

final class LearnedTermsTests: XCTestCase {
    private let known: (String) -> Bool = { ["the", "we", "use", "for", "call", "today", "and"].contains($0) }

    func testCacheReusesUnchangedHistoryAndDropsRemovedEntries() {
        var cache = LearnedTerms.Cache()
        var checks = 0
        func known(_ word: String) -> Bool { checks += 1; return false }
        let entry = "Use Connectware twice Connectware"
        XCTAssertEqual(cache.extract(from: [entry], excluding: [], isKnownWord: known), [])
        XCTAssertEqual(cache.extract(from: ["connectware", entry], excluding: [], isKnownWord: known), ["Connectware"])
        XCTAssertEqual(cache.extract(from: [entry, entry], excluding: ["CONNECTWARE"], isKnownWord: known), [])
        XCTAssertEqual(cache.extract(from: [entry, entry], excluding: [], isKnownWord: known), ["Connectware"])
        XCTAssertEqual(checks, 1)
        XCTAssertEqual(cache.extract(from: ["connectware"], excluding: [], isKnownWord: known), [])
        XCTAssertEqual(cache.extract(from: [entry], excluding: [], isKnownWord: known), [])
        XCTAssertEqual(checks, 2)
    }

    func testLearnsNamesSeenInTwoDictations() {
        let texts = ["We use FAXedge for fax", "Call FAXedge today", "Only once: ConnectAI"]
        XCTAssertEqual(LearnedTerms.extract(from: texts, excluding: [], isKnownWord: known), ["FAXedge"])
    }

    func testSkipsExcludedAndAllCapsWords() {
        let texts = ["Use FAXedge and API", "FAXedge and API"]
        XCTAssertEqual(LearnedTerms.extract(from: texts, excluding: ["faxedge"], isKnownWord: known), [])
    }

    func testNeverLearnsTokenLookingWords() {
        let token = "ghpAbcdefghijklmnopqrstuvwxyz1234"
        let texts = ["use \(token) now", "again \(token)"]
        XCTAssertEqual(LearnedTerms.extract(from: texts, excluding: [], isKnownWord: known), [])
    }
}
