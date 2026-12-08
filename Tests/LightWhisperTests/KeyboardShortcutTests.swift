import Carbon
import XCTest
import LightWhisperCore

final class KeyboardShortcutTests: XCTestCase {
    func testNavigationKeysCanBeUsedWithoutModifiers() {
        XCTAssertTrue(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_Home)))
        XCTAssertTrue(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_PageUp)))
        XCTAssertTrue(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_PageDown)))
        XCTAssertTrue(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_End)))
    }

    func testOtherRegularKeysStillRequireModifiers() {
        XCTAssertFalse(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_ANSI_A)))
        XCTAssertFalse(ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: UInt32(kVK_Space)))
    }
}
