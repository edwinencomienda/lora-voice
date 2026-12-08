import XCTest
import LightWhisperCore

final class ShortcutModeTests: XCTestCase {
    func testAutoDistinguishesTapAndHoldAtBoundary() {
        XCTAssertFalse(ShortcutMode.auto.shouldStopOnRelease(after: 0.0))
        XCTAssertFalse(ShortcutMode.auto.shouldStopOnRelease(after: ShortcutMode.holdThreshold - 0.001))
        XCTAssertTrue(ShortcutMode.auto.shouldStopOnRelease(after: ShortcutMode.holdThreshold))
        XCTAssertTrue(ShortcutMode.auto.shouldStopOnRelease(after: 2))
    }

    func testAutoUsesInputEventTimingForTapAndHold() {
        let press: UInt64 = 5_000_000_000
        let tap = ShortcutMode.elapsedSeconds(from: press, to: press + 100_000_000)
        let hold = ShortcutMode.elapsedSeconds(from: press, to: press + 350_000_000)
        XCTAssertFalse(ShortcutMode.auto.shouldStopOnRelease(after: tap))
        XCTAssertTrue(ShortcutMode.auto.shouldStopOnRelease(after: hold))
        XCTAssertEqual(ShortcutMode.elapsedSeconds(from: press, to: press - 1), 0)
    }

    func testToggleAndHoldIgnorePressDuration() {
        for duration in [0.0, 0.3, 2.0] {
            XCTAssertFalse(ShortcutMode.toggle.shouldStopOnRelease(after: duration))
            XCTAssertTrue(ShortcutMode.hold.shouldStopOnRelease(after: duration))
        }
    }
}
