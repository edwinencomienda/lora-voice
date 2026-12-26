import XCTest
import LoraVoiceCore

final class DictationSocketTests: XCTestCase {
    func testRevisionsReplaceDraftAndNeverBecomeResults() throws {
        var events = DictationEvents()
        func receive(_ text: String) throws -> DictationEvents.Action {
            try events.receive(Data(text.utf8))
        }
        XCTAssertEqual(try receive(#"{"type":"session.begin"}"#), .began)
        XCTAssertEqual(try receive(#"{"type":"session.turn","turn_order":0,"transcript":"Sam"}"#), .caption("Sam"))
        XCTAssertEqual(try receive(#"{"type":"session.turn","turn_order":0,"transcript":"Send it"}"#), .caption("Send it"))
        XCTAssertEqual(try receive(#"{"type":"session.turn","turn_order":1,"transcript":"to Sam"}"#), .caption("Send it to Sam"))
        XCTAssertEqual(try receive(#"{"type":"session.error","fatal":false}"#), .none)
        XCTAssertEqual(try receive(#"{"type":"session.warning","warning_code":4103}"#), .caption(""))
        XCTAssertEqual(try receive(#"{"type":"session.turn","turn_order":2,"transcript":"late"}"#), .none)
        XCTAssertEqual(try receive(#"{"type":"session.result","text":"Done"}"#), .result)
    }

    func testFailureWithoutFinal() throws {
        var events = DictationEvents()
        for message in [#"{"type":"session.error","fatal":true}"#, #"{"type":"session.termination"}"#] {
            XCTAssertEqual(try events.receive(Data(message.utf8)), .failed)
        }
        XCTAssertThrowsError(try events.receive(Data()))
    }

    func testTurnsHaveSeparateRedactedContext() {
        let context = DictationContext(description: "Software", recentDictations: [
            "Hello", "password: hunter22", "Last line"
        ], textBeforeCursor: "Notes: Last line")
        let fields = STTPrompt.socketFields(for: context)
        XCTAssertEqual(fields.turns, ["Hello", "password: [redacted]"])
        XCTAssertEqual(fields.prompt, "Software\nNotes: Last line")
        XCTAssertTrue(STTPrompt.socketFields(for: DictationContext()).turns.isEmpty)
    }

    func testConfidenceAppliesPerRecordingEvenWhenTextMatches() throws {
        let words = try JSONDecoder().decode([RecognitionWord].self, from: Data(#"""
        [{"text":"LoraVoice,","confidence":0.4},{"text":"OtherThing","confidence":0.8},
         {"text":"Vanished","confidence":0.1},{"text":"NoScore"}]
        """#.utf8))
        let blocked = LearnedTerms.uncertainTerms(in: "LoraVoice OtherThing NoScore", words: words)
        XCTAssertEqual(blocked, ["loravoice"])
        var cache = LearnedTerms.Cache()
        let texts = ["LoraVoice", "LoraVoice"]
        XCTAssertTrue(cache.extract(from: texts, uncertain: [blocked, []], excluding: [], isKnownWord: { _ in false }).isEmpty)
        XCTAssertEqual(cache.extract(from: texts, excluding: [], isKnownWord: { _ in false }), ["LoraVoice"])
    }
}
