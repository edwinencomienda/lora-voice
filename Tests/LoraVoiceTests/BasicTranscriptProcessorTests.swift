import XCTest
import LoraVoiceCore

final class BasicTranscriptProcessorTests: XCTestCase {
    func testRemovesAbandonedRestartsAndTrailingFillers() {
        for (input, expected) in [
            ("For example, yeah, for example, the previous one.", "For example the previous one"),
            ("For example, for example, the next one.", "For example the next one"),
            ("Can you, um, can you check the logs?", "Can you check the logs?"),
            ("We need to, I mean, we need to try again.", "We need to try again"),
            ("I, I think the the change works, but yeah.", "I think the change works"),
            ("It works better but yeah", "It works better"),
            ("It works, I mean like, most of the time.", "It works most of the time"),
            ("1. Check the the logs.\n2. Try again, but yeah.", "1. Check the logs.\n2. Try again.")
        ] {
            let result = BasicTranscriptProcessor.clean(input)
            XCTAssertEqual(result, expected, input)
            XCTAssertEqual(BasicTranscriptProcessor.clean(result), expected)
        }
    }

    func testYouKnowAsides() {
        for (input, expected) in [
            ("I like it, you know.", "I like it"),
            ("Add a, you know, filter", "Add a filter"),
            ("Can we, you know, uh, move it?", "Can we move it?"),
            ("It works, you know. Try it.", "It works. Try it."),
            ("Do you know Sam?", "Do you know Sam?"),
            ("Ask someone you know", "Ask someone you know"),
            ("Keep “I like it, you know.”", "Keep “I like it, you know.”")
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(input), expected, input)
        }
    }

    func testKeepsTheCorrectedValue() {
        for (input, expected) in [
            ("Meet on Tuesday, no wait, Wednesday.", "Meet on Wednesday"),
            ("Can we meet at 3 PM, I mean 4 PM?", "Can we meet at 4 PM?"),
            ("Don't schedule it for Monday, sorry, I mean Friday.", "Don't schedule it for Friday"),
            ("Move it to 10:30, make that 11:15.", "Move it to 11:15")
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(input), expected)
        }
    }

    func testPreservesEmphasisMeaningfulFillersAndAmbiguousCorrections() {
        for text in [
            "So yeah I really, really like that", "No, no, that's not what I mean",
            "You know what I mean?", "I mean it", "But yeah", "Like this?",
            "Please don't go, go home instead", "We had had enough",
            "Keep the phrase “for example, yeah, for example”",
            "Use version 1.2, I mean 3.4", "Tuesday, I mean the whole day",
            "I don't mean Monday, I mean Friday", "Not Tuesday, I mean Wednesday", "The value is 1,500, make that 2,500"
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(text), text)
        }
    }

    func testSpokenEnumerationAfterIntro() {
        let input = "A few things to update. Number 1, navigation. Number 2, the menu. And number 3 is the footer."
        XCTAssertEqual(BasicTranscriptProcessor.clean(input),
                       "A few things to update.\n\n1. Navigation.\n2. The menu.\n3. The footer.")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Two changes. Number 1 is the title, number 2 is the date."),
                       "Two changes.\n\n1. The title\n2. The date.")
    }

    func testShortEnumerationKeepsInternalPunctuation() {
        for (input, expected) in [
            ("Number 1, iOS, number 2, getUser", "1. iOS\n2. getUser"),
            ("Number one, start. Number two, stop.", "1. Start.\n2. Stop."),
            ("Number 1 budget 1,500 and number 2 version 2.1", "1. Budget 1,500\n2. Version 2.1"),
            ("Tasks:\nNumber 1: Check logs\nNumber 2: Fix errors", "Tasks:\n\n1. Check logs\n2. Fix errors"),
            ("Number one, hello, sir, number two, how are you?", "1. Hello, sir\n2. How are you?")
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(input), expected)
            XCTAssertEqual(BasicTranscriptProcessor.clean(expected), expected)
        }
    }

    func testOrdinaryNumberReferencesAreNotLists() {
        for text in ["Ticket number 1 is open, number 2 is closed", "Number one priority",
                     "Number 1, number 2", "Number 1 is red, number 3 is green",
                     "Number one is better than number two today", "Number 1.5 and number 2.5", "Choose number one or number two"] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(text), text)
        }
    }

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
            XCTAssertEqual(BasicTranscriptProcessor.clean("\(opener), let’s go."), "\(opener.replacingOccurrences(of: ",", with: "")) let’s go")
        }
    }

    func testShortRepliesKeepChatPunctuation() {
        XCTAssertEqual(BasicTranscriptProcessor.clean("Awesome, thank you."), "Awesome thank you")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Use version 2.1."), "Use version 2.1")
        XCTAssertEqual(BasicTranscriptProcessor.clean("Ready?"), "Ready?")
    }

    func testShortChatCommas() {
        for (input, expected) in [
            ("Just let me know, sir.", "Just let me know sir"),
            ("Thank you, sir.", "Thank you sir"),
            ("Yes, sir.", "Yes sir"),
            ("All right, perfect", "All right perfect"),
            ("Okay, let's do it.", "Okay let's do it"),
            ("Hello, how are you?", "Hello how are you?"),
            ("Hi, sir, what's up?", "Hi sir what's up?"),
            ("Hello sir, how are you?", "Hello sir how are you?"),
            ("Perfect, thank you, sir!", "Perfect thank you sir!"),
            ("Please let me know when you get back home, sir.", "Please let me know when you get back home sir")
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(input), expected)
            XCTAssertEqual(BasicTranscriptProcessor.clean(expected), expected)
        }
    }

    func testPreservesStructuredAndAmbiguousCommas() {
        for text in [
            "Okay, so it works, if possible, and we can continue",
            "Please let me know when you get back home tonight, sir",
            "Okay, send 1,500 units", "Buy apples, pears, and grapes",
            "Okay, buy bread, milk, and eggs", "If it fails, try again",
            "Hi Alex, can we meet?", "Hi Alex,\n\nThank you, sir.",
            "Okay, let's go. Thank you, sir.", "Email me at hello@example.com, please",
            "Yes, use version 2.1", "Call foo(a, b), please"
        ] {
            XCTAssertEqual(BasicTranscriptProcessor.clean(text), text)
        }
    }
}
