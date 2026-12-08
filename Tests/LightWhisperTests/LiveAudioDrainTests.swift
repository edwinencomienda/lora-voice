import XCTest
import LightWhisperCore

final class LiveAudioDrainTests: XCTestCase {
    @MainActor
    func testLiveAudioDrainProcessesEveryAcceptedFrameBeforeFinishing() async {
        var received: [[Float]] = []
        let drain = LiveAudioDrain { received.append($0) }

        drain.yield([1, 2])
        drain.yield([3])
        drain.yield([4, 5, 6])
        await drain.finish()

        XCTAssertEqual(received, [[1, 2], [3], [4, 5, 6]])
    }

    func testCappedSampleBufferPreservesOnlyNewestSamplesInOrder() {
        var buffer = CappedSampleBuffer()

        buffer.append([1, 2, 3], maximumCount: 5)
        buffer.append([4, 5, 6, 7], maximumCount: 5)

        XCTAssertEqual(buffer.values, [3, 4, 5, 6, 7])
        buffer.reset()
        XCTAssertEqual(buffer.values, [])
    }

    func testCappedSampleBufferStaysBoundedAcrossLongStreams() {
        var buffer = CappedSampleBuffer()

        for value in 0..<10_000 {
            buffer.append([Float(value)], maximumCount: 480)
        }

        XCTAssertEqual(buffer.values.count, 480)
        XCTAssertEqual(buffer.values.first, 9_520)
        XCTAssertEqual(buffer.values.last, 9_999)
    }
}
