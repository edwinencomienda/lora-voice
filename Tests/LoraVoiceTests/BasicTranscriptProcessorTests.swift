import XCTest
import LoraVoiceCore

final class BasicTranscriptProcessorTests: XCTestCase {
    func testPreservesNumberedListAndParagraphs() {
        let input = "Three tasks:\r\n1. Fix the login.\r\n2. Update the report.\r\n\r\n3. Send the email."
        XCTAssertEqual(BasicTranscriptProcessor.clean(input), "Three tasks:\n1. Fix the login.\n2. Update the report.\n\n3. Send the email.")
    }

    func testCleansFillersAndSpacingWithoutJoiningLines() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("  Um, first   point .\nUh, second point? "), "first point.\nsecond point?")
    }

    func testSingleSentencePunctuationRegardlessOfLength() {
        let sentence = "Please check the deployment logs and let me know when the update is ready"
        XCTAssertEqual(BasicTranscriptProcessor.clean(sentence + "."), sentence)
        XCTAssertEqual(BasicTranscriptProcessor.clean(sentence + "!"), sentence + "!")
        XCTAssertEqual(BasicTranscriptProcessor.clean(sentence + "?"), sentence + "?")
    }

    func testKeepsPeriodsForMultipleSentencesAndStructuredMessages() {
        for text in ["It works. Thanks.", "Ready? Go ahead.", "Hi Sam,\n\nThanks for checking.", "- Save it.\n- Send it."] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(text), text)
        }
    }

    func testSingleLineEmailKeepsBodyAndSeparatesGreetingAndSignature() {
        let bodies = [
            "I just wanted to follow up on the issue we discussed yesterday. If you have any updates, please let me know when you get the chance.",
            "I just wanted to follow up on the issue we discussed yesterday. I was wondering if you have any updates on this. Please let me know when you get the chance."
        ]
        for body in bodies {
            let expected = "Hey John,\n\n\(body)\n\nThanks,\nEdwin"
            XCTAssertEqual(BasicTranscriptProcessor.clean("Hey John, \(body) Thanks, Edwin."), expected)
            XCTAssertEqual(BasicTranscriptProcessor.clean(expected), expected)
        }
    }

    func testEmailFormattingRequiresDistinctSenderAndRecipient() {
        for text in ["Hey John, can you check? Thanks, John.", "Hey John, can you check? Thanks.",
                     "Can you check? Thanks, Edwin.", "Hi Sam,\n\nCan you check?\n\nBest, Alex"] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(text), text)
        }
    }

    func testPreservesConversationalOpenings() {
        for opener in ["So yeah", "Okay", "All right, perfect", "Hmm", "Ah"] {
            XCTAssertEqual(BasicTranscriptProcessor.clean("\(opener), let’s go."), "\(opener), let’s go")
        }
    }

    func testShortRepliesKeepChatPunctuation() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("Awesome, thank you."), "Awesome, thank you")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Use version 2.1."), "Use version 2.1")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Ready?"), "Ready?")
    }

    func testPreservesCommasAroundPhrasesAndDirectAddress() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("Okay, so it works, if possible, and we can continue."), "Okay, so it works, if possible, and we can continue")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Thank you, sir."), "Thank you, sir")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Yes, sir."), "Yes, sir")
    }

}
