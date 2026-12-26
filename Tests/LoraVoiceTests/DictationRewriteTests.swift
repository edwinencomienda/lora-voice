import XCTest
import LoraVoiceCore

final class DictationRewriteTests: XCTestCase {
    func testRepeatedClosingRequestCannotDisappear() {
        let original = "Send the report to the team and let's send it to this team today please"
        let result = DictationRewrite.select(original: original, rewrite: "Send the report to the team.", failed: false)
        XCTAssertEqual(result.choice, .incompleteRewrite)
        XCTAssertEqual(result.text, original)
        XCTAssertEqual(BasicTranscriptProcessor.clean(result.text), original)
    }

    func testDroppedClauseInLongMessage() {
        let intro = String(repeating: "Please check the figures carefully. ", count: 8)
        let original = intro + "Keep the second copy private. Thanks."
        XCTAssertEqual(DictationRewrite.select(original: original, rewrite: intro + "Thanks.", failed: false).text, original)
    }

    func testDistributedShortening() {
        let original = "Please send both copies today and check the totals first"
        XCTAssertEqual(DictationRewrite.select(original: original, rewrite: "Send copies and check totals.", failed: false).text, original)
    }

    func testFormattingAndSmallCorrectionsStillWork() {
        for (source, edited) in [
            ("Um uh er um let's do this please", "Let’s do this, please."),
            ("Send it to Alex sorry I mean Sam", "Send it to Sam"),
            ("Number one check the report number two send the copies", "1. Check the report\n2. Send the copies")
        ] {
            XCTAssertEqual(DictationRewrite.select(original: source, rewrite: edited, failed: false).text, edited)
        }
    }

    func testUnavailableResults() {
        XCTAssertEqual(DictationRewrite.select(original: " Original ", rewrite: "Other", failed: true).text, "Original")
        XCTAssertEqual(DictationRewrite.select(original: "Original", rewrite: "  ", failed: false).text, "Original")
        XCTAssertEqual(DictationRewrite.select(original: "", rewrite: "Only result", failed: false).text, "Only result")
    }
}
