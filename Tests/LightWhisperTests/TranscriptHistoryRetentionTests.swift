import XCTest
import LightWhisperCore

final class TranscriptHistoryRetentionTests: XCTestCase {
    func testKeepsNewestHundredEntriesInOrder() {
        let newestFirst = Array((1...105).reversed())
        let retained = TranscriptHistoryRetention.retainNewest(newestFirst)
        XCTAssertEqual(retained.count, 100)
        XCTAssertEqual(retained.first, 105)
        XCTAssertEqual(retained.last, 6)
    }

    func testShortHistoryAndRecordingLimit() {
        XCTAssertEqual(TranscriptHistoryRetention.retainNewest([3, 2, 1]), [3, 2, 1])
        XCTAssertEqual(TranscriptHistoryRetention.recordingLimit, 10)
    }
}
