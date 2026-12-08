import XCTest
import LightWhisperCore

final class BasicTranscriptProcessorTests: XCTestCase {
    func testPreservesNumberedListAndParagraphs() {
        let input = "Three tasks:\r\n1. Fix the login.\r\n2. Update the report.\r\n\r\n3. Send the email."
        XCTAssertEqual(BasicTranscriptProcessor.clean(input), "Three tasks:\n1. Fix the login.\n2. Update the report.\n\n3. Send the email")
    }

    func testCleansFillersAndSpacingWithoutJoiningLines() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("  Um, first   point .\nUh, second point? "), "first point.\nsecond point?")
    }
    func testPreservesCommasAroundPhrasesAndDirectAddress() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("Okay, so it works, if possible, and we can continue."), "Okay, so it works, if possible, and we can continue")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Thank you, sir."), "Thank you, sir")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Yes, sir."), "Yes, sir")
    }

}
