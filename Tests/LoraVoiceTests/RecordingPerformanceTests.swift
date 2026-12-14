import XCTest
import LoraVoiceCore

final class RecordingPerformanceTests: XCTestCase {
    func testTailDuringSpeechAndPauses() {
        for silence: Double? in [nil, 0, 20, 40, 59.99] {
            XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 25, trailingSilence: silence), 25)
        }
        for (silence, expected) in [(60, 20), (79, 20), (80, 10), (99, 10), (100, 0), (120, 0)] {
            XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 25, trailingSilence: Double(silence)), expected)
        }
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 0, trailingSilence: 80), 0)
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 200, trailingSilence: 80), 185)
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 10, trailingSilence: 80), 4)
    }

    func testPCMClippingRoundingAndChunkBoundaries() {
        let values: [Float] = [-2, -1, -0.5, -0.125, 0, 0.125, 0.5, 1, 2, 2.5 / 32767, -2.5 / 32767]
        for count in [0, 1, 11, 320, 4095, 4096, 4097, 16003] {
            let samples = (0..<count).map { values[$0 % values.count] }
            let bytes = samples.withUnsafeBytes(PCM16.encode)
            XCTAssertEqual(bytes.count, count * 2)
            bytes.withUnsafeBytes { raw in
                for (i, sample) in samples.enumerated() {
                    let actual = raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self).littleEndian
                    let scaled = max(-1, min(1, sample)) * 32767
                    XCTAssertLessThanOrEqual(abs(Float(actual) - scaled), 0.5)
                }
            }
        }
    }
}
