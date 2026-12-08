import Foundation

public enum PreferencesStore {
    /// Use the app's bundle domain even when running the unbundled development binary.
    public static let applicationDomain = "com.edwinencomienda.lightwhisper"
    public static let legacyDevelopmentDomain = "LightWhisper"

    public static let shared: UserDefaults = make(
        domain: applicationDomain,
        legacyDomain: legacyDevelopmentDomain
    )

    public static func make(domain: String, legacyDomain: String) -> UserDefaults {
        // Foundation rejects a suite whose name is the current app's own bundle ID.
        // The standard defaults already write to that domain for a bundled app.
        let store = Bundle.main.bundleIdentifier == domain ? UserDefaults.standard : UserDefaults(suiteName: domain)
        guard let defaults = store else {
            preconditionFailure("Unable to open preferences domain: \(domain)")
        }
        // Only migrate a development-only installation. Never overwrite or merge into
        // an existing app domain: missing keys may have been deliberately cleared.
        if (defaults.persistentDomain(forName: domain) ?? [:]).isEmpty,
           let legacy = defaults.persistentDomain(forName: legacyDomain), !legacy.isEmpty {
            defaults.setPersistentDomain(legacy, forName: domain)
        }
        return defaults
    }
}
