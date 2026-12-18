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

    func testSteadySpeechMovesPeaksBetweenNeighborsAndSilenceStaysFlat() {
        for index in 0..<9 {
            for step in 0...40 {
                let time = Double(step) / 20
                XCTAssertEqual(WaveformLevel.barHeight(index: index, level: 0, time: time), 3)
                XCTAssertTrue((3...16).contains(WaveformLevel.barHeight(index: index, level: 1, time: time)))
            }
        }
        for index in 0..<8 {
            let differences = (0...40).map { step in
                let time = Double(step) / 20
                return WaveformLevel.barHeight(index: index, level: 0.7, time: time)
                    - WaveformLevel.barHeight(index: index + 1, level: 0.7, time: time)
            }
            XCTAssertTrue(differences.contains { $0 > 2 })
            XCTAssertTrue(differences.contains { $0 < -2 })
        }
    }
}
