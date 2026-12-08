import Foundation
import XCTest
import LightWhisperCore

final class PreferencesStoreTests: XCTestCase {
    func testDevelopmentPreferencesMigrateOnlyWhenAppDomainIsEmpty() {
        let domain = "test.lightwhisper.\(UUID().uuidString)"
        let legacy = "\(domain).legacy"
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            defaults.removePersistentDomain(forName: legacy)
        }
        defaults.setPersistentDomain(["model": "legacy", "oldOnly": true], forName: legacy)
        let store = PreferencesStore.make(domain: domain, legacyDomain: legacy)
        XCTAssertEqual(store.string(forKey: "model"), "legacy")
        store.set("current", forKey: "model")
        store.removeObject(forKey: "oldOnly")
        let reopened = PreferencesStore.make(domain: domain, legacyDomain: legacy)
        XCTAssertEqual(reopened.string(forKey: "model"), "current")
        XCTAssertNil(reopened.object(forKey: "oldOnly"))
    }

    func testExistingAppPreferencesTakePrecedence() {
        let domain = "test.lightwhisper.\(UUID().uuidString)"
        let legacy = "\(domain).legacy"
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            defaults.removePersistentDomain(forName: domain)
            defaults.removePersistentDomain(forName: legacy)
        }
        defaults.setPersistentDomain(["model": "app"], forName: domain)
        defaults.setPersistentDomain(["model": "legacy", "oldOnly": true], forName: legacy)
        let store = PreferencesStore.make(domain: domain, legacyDomain: legacy)
        XCTAssertEqual(store.string(forKey: "model"), "app")
        XCTAssertNil(store.object(forKey: "oldOnly"))
    }
}
