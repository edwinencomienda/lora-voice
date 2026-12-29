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

    func testBluetoothTailFloorAndPauseTapering() {
        for silence: Double? in [nil, 0, 20, 40, 59.99] {
            XCTAssertEqual(
                RecordingTail.waitMilliseconds(setting: 25, trailingSilence: silence, isBluetooth: true),
                RecordingTail.bluetoothTransportFloorMilliseconds
            )
        }
        // Pausing before stop tapers the Bluetooth floor down to 0 ms at >=100 ms silence.
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 25, trailingSilence: 60, isBluetooth: true), 80)
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 25, trailingSilence: 80, isBluetooth: true), 40)
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 25, trailingSilence: 100, isBluetooth: true), 0)
        // Explicit 0 ms setting is respected, and settings above the floor are preserved.
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 0, trailingSilence: nil, isBluetooth: true), 0)
        XCTAssertEqual(RecordingTail.waitMilliseconds(setting: 200, trailingSilence: nil, isBluetooth: true), 200)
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
