import XCTest
import LoraVoiceCore

final class WaveformLevelTests: XCTestCase {
    func testRawMicrophoneHasQuietZoneAndRoomForLoudSpeech() {
        func level(_ rms: Float) -> Double { WaveformLevel.amplitude(rms: rms, conditioner: nil) }
        XCTAssertEqual(level(0), 0)
        XCTAssertEqual(level(0.005), 0)
        XCTAssertLessThan(level(0.01), 0.05)
        XCTAssertEqual(level(0.053), 0.5, accuracy: 0.01)
        XCTAssertEqual(level(0.3), 1)
    }

    func testPauseAfterSpeechClosesMeterEvenWithResidualGain() {
        var conditioner = SpeechAudioConditioner(sampleRate: 16_000)
        func level(_ rms: Float) -> Double { WaveformLevel.amplitude(rms: rms, conditioner: conditioner) }
        XCTAssertEqual(level(0.02), 0)
        var speech = (0..<640).map { Float(sin(Double($0) * 0.1)) * 0.2 }
        conditioner.processFrames(&speech, count: 640)
        XCTAssertEqual(level(0.14), 0.66, accuracy: 0.01)
        XCTAssertEqual(level(0.3), 1)
        var silence = [Float](repeating: 0, count: 320)
        conditioner.processFrames(&silence, count: 320)
        silence = [Float](repeating: 0, count: 320)
        conditioner.processFrames(&silence, count: 320)
        XCTAssertEqual(level(0.02), 0)
    }

    func testSpringBarsRiseWithSpeechAndSettleInSilence() {
        for index in 0..<7 {
            var bar = SpringBar()
            var peak = bar.height
            for step in 0...120 {
                let time = Double(step) / 30
                bar.advance(toward: WaveformLevel.barTarget(index: index, level: 1, time: time), by: 1.0 / 30)
                XCTAssertTrue((5...24).contains(bar.height))
                peak = max(peak, bar.height)
            }
            XCTAssertGreaterThan(peak, 14)
            for step in 0...60 {
                bar.advance(toward: WaveformLevel.barTarget(index: index, level: 0, time: Double(step) / 30), by: 1.0 / 30)
            }
            XCTAssertEqual(bar.height, 5, accuracy: 0.05)
        }
    }
}
