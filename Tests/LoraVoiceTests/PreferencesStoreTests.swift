import Foundation
import XCTest
import LoraVoiceCore

final class PreferencesStoreTests: XCTestCase {
    func testDevelopmentPreferencesMigrateOnlyWhenAppDomainIsEmpty() {
        let domain = "test.loravoice.\(UUID().uuidString)"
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
        let domain = "test.loravoice.\(UUID().uuidString)"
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

    func testFirstNonEmptyLegacyDomainWins() {
        let domain = "test.loravoice.\(UUID().uuidString)"
        let renamed = "\(domain).renamed"
        let development = "\(domain).development"
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            [domain, renamed, development].forEach { defaults.removePersistentDomain(forName: $0) }
        }
        defaults.setPersistentDomain(["model": "development"], forName: development)
        defaults.setPersistentDomain(["model": "renamed", "history": [1, 2]], forName: renamed)
        let store = PreferencesStore.make(domain: domain, legacyDomains: [renamed, development])
        XCTAssertEqual(store.string(forKey: "model"), "renamed")
        XCTAssertEqual(store.array(forKey: "history") as? [Int], [1, 2])
    }

    func testEmptyLegacyDomainIsSkipped() {
        let domain = "test.loravoice.\(UUID().uuidString)"
        let renamed = "\(domain).renamed"
        let development = "\(domain).development"
        let defaults = UserDefaults(suiteName: domain)!
        defer {
            [domain, renamed, development].forEach { defaults.removePersistentDomain(forName: $0) }
        }
        defaults.setPersistentDomain(["model": "development"], forName: development)
        let store = PreferencesStore.make(domain: domain, legacyDomains: [renamed, development])
        XCTAssertEqual(store.string(forKey: "model"), "development")
    }
}
