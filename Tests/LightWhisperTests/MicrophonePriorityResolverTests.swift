import XCTest
import LightWhisperCore

final class MicrophonePriorityResolverTests: XCTestCase {
    func testReconnectedUniqueNameInheritsOldPriority() {
        let saved = [MicrophoneIdentity(uid: "old-usb", name: "USB PnP Audio Device"), MicrophoneIdentity(uid: "builtin", name: "Built-in"), MicrophoneIdentity(uid: "new-usb", name: "USB PnP Audio Device")]
        let connected = [MicrophoneIdentity(uid: "builtin", name: "Built-in"), MicrophoneIdentity(uid: "new-usb", name: "USB PnP Audio Device")]
        XCTAssertEqual(MicrophonePriorityResolver.resolve(priority: saved, connected: connected), "new-usb")
    }

    func testAmbiguousConnectedNamesDoNotInheritOldPriority() {
        let saved = [MicrophoneIdentity(uid: "old", name: "USB Mic"), MicrophoneIdentity(uid: "builtin", name: "Built-in"), MicrophoneIdentity(uid: "a", name: "USB Mic")]
        let connected = [MicrophoneIdentity(uid: "a", name: "USB Mic"), MicrophoneIdentity(uid: "b", name: "USB Mic"), MicrophoneIdentity(uid: "builtin", name: "Built-in")]
        XCTAssertEqual(MicrophonePriorityResolver.resolve(priority: saved, connected: connected), "builtin")
    }

    func testExplicitPriorityStillWins() {
        let saved = [MicrophoneIdentity(uid: "builtin", name: "Built-in"), MicrophoneIdentity(uid: "old", name: "USB Mic")]
        let connected = [MicrophoneIdentity(uid: "new", name: "USB Mic"), MicrophoneIdentity(uid: "builtin", name: "Built-in")]
        XCTAssertEqual(MicrophonePriorityResolver.resolve(priority: saved, connected: connected), "builtin")
    }
}

extension MicrophonePriorityResolverTests {
    func testGroupsReconnectedAliasesWithoutDeletingSavedIdentities() {
        let saved = [MicrophoneIdentity(uid: "old", name: "USB Mic"), MicrophoneIdentity(uid: "builtin", name: "Built-in"), MicrophoneIdentity(uid: "new", name: "USB Mic")]
        let connected = [MicrophoneIdentity(uid: "new", name: "USB Mic"), MicrophoneIdentity(uid: "builtin", name: "Built-in")]
        let groups = MicrophonePriorityResolver.groups(priority: saved, connected: connected)
        XCTAssertEqual(groups.map(\.displayed.uid), ["new", "builtin"])
        XCTAssertEqual(groups[0].saved.map(\.uid), ["old", "new"])
        XCTAssertTrue(groups[0].isConnected)
    }

    func testDoesNotGroupAmbiguousConnectedNames() {
        let saved = [MicrophoneIdentity(uid: "old", name: "USB Mic"), MicrophoneIdentity(uid: "a", name: "USB Mic"), MicrophoneIdentity(uid: "b", name: "USB Mic")]
        let connected = Array(saved.dropFirst())
        let groups = MicrophonePriorityResolver.groups(priority: saved, connected: connected)
        XCTAssertEqual(groups.map(\.displayed.uid), ["old", "a", "b"])
        XCTAssertFalse(groups[0].isConnected)
    }
}
