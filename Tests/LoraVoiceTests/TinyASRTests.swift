import AVFoundation
import LoraVoiceCore
import LoraVoiceTinyASR
import XCTest

final class TinyASRTests: XCTestCase {
    func testAssembleJoinsWordsAndParagraphs() {
        let words = TinyASRText.words(fromJSON: """
        [{"text":"Hello","start":0,"end":1},{"text":"there.","start":1,"end":2},
         {"text":"\\n\\n","start":2,"end":2,"join":true},{"text":"Next","start":3,"end":4}]
        """)
        XCTAssertEqual(TinyASRText.assemble(words), "Hello there.\n\nNext")
    }

    func testAssembleDropsTrailingEllipsis() {
        XCTAssertEqual(TinyASRText.assemble([.init(text: "and"), .init(text: "then...")]), "and then")
        XCTAssertEqual(TinyASRText.assemble([]), "")
    }

    /// Runs the real model on speech made with macOS `say`.
    func testTranscribesSpokenSentence() async throws {
        let models = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/LoraVoice/Resources/TinyASR")
        let audio = FileManager.default.temporaryDirectory.appendingPathComponent("tinyasr-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: audio) }
        let say = Process()
        say.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        say.arguments = ["--data-format=LEF32@16000", "-o", audio.path,
                         "Please send the report to the team tomorrow morning."]
        try say.run()
        say.waitUntilExit()

        let file = try AVAudioFile(forReading: audio)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                                    frameCapacity: AVAudioFrameCount(file.length)))
        try file.read(into: buffer)
        let channel = try XCTUnwrap(buffer.floatChannelData)
        let samples = Array(UnsafeBufferPointer(start: channel[0], count: Int(buffer.frameLength)))
        try XCTSkipIf(samples.isEmpty, "`say` produced no audio on this machine")

        let started = Date()
        let text = try await TinyASRRecognizer(modelDirectory: models).transcribe(samples)
        print("TinyASR heard: \(text) (\(samples.count / 16_000)s audio, \(Date().timeIntervalSince(started))s)")
        XCTAssertTrue(text.lowercased().contains("report"), text)
        XCTAssertTrue(text.lowercased().contains("tomorrow"), text)
    }
}
