import XCTest
import LoraVoiceCore

final class AppVersionTests: XCTestCase {
    func testParsesPlainAndTaggedVersions() {
        XCTAssertEqual(AppVersion("0.1.0")?.description, "0.1.0")
        XCTAssertEqual(AppVersion("v1.12.3")?.description, "1.12.3")
    }

    func testRejectsMalformedVersions() {
        for bad in ["", "v", "1", "1.2", "1.2.3.4", "1..3", "1.2.x", "1.2.3-beta", "V1.2.3", " 1.2.3", "1.2.٣", "1.2.9999999999"] {
            XCTAssertNil(AppVersion(bad), bad)
        }
    }

    func testOrdersNumericallyNotLexically() {
        XCTAssertLessThan(AppVersion("0.9.0")!, AppVersion("0.10.0")!)
        XCTAssertLessThan(AppVersion("0.1.0")!, AppVersion("0.1.1")!)
        XCTAssertLessThan(AppVersion("0.99.99")!, AppVersion("1.0.0")!)
        XCTAssertEqual(AppVersion("v0.1.0")!, AppVersion("0.1.0")!)
        XCTAssertFalse(AppVersion("0.2.0")! < AppVersion("0.1.9")!)
    }

    func testCheckIsDueWithoutAPreviousCheck() {
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: nil, now: Date()))
    }

    func testCheckIsDueOnlyAfterTheInterval() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertFalse(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(-3600), now: now))
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(-UpdateCheckPolicy.interval), now: now))
    }

    func testCheckIsDueWhenTheClockMovedBackwards() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        XCTAssertTrue(UpdateCheckPolicy.isDue(lastCheck: now.addingTimeInterval(3600), now: now))
    }
}
