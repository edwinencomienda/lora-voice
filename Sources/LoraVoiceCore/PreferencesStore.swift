import Foundation

public enum PreferencesStore {
    /// Use the app's bundle domain even when running the unbundled development binary.
    public static let applicationDomain = "com.edwinencomienda.loravoice"
    /// Older homes for the same preferences, checked in order when the app domain is empty:
    /// the bundle ID from before the app was renamed to Lora Voice, then the unbundled
    /// development binary's domain.
    public static let legacyDomains = ["com.edwinencomienda.lightwhisper", "LightWhisper"]

    public static let shared: UserDefaults = make(
        domain: applicationDomain,
        legacyDomains: legacyDomains
    )

    public static func make(domain: String, legacyDomain: String) -> UserDefaults {
        make(domain: domain, legacyDomains: [legacyDomain])
    }

    public static func make(domain: String, legacyDomains: [String]) -> UserDefaults {
        // Foundation rejects a suite whose name is the current app's own bundle ID.
        // The standard defaults already write to that domain for a bundled app.
        let store = Bundle.main.bundleIdentifier == domain ? UserDefaults.standard : UserDefaults(suiteName: domain)
        guard let defaults = store else {
            preconditionFailure("Unable to open preferences domain: \(domain)")
        }
        // Only copy into an empty app domain, from the first legacy domain that has data.
        // Never overwrite or merge into an existing app domain: missing keys may have been
        // deliberately cleared. The legacy domain is left in place as a fallback.
        if (defaults.persistentDomain(forName: domain) ?? [:]).isEmpty,
           let legacy = legacyDomains.lazy.compactMap({ defaults.persistentDomain(forName: $0) }).first(where: { !$0.isEmpty }) {
            defaults.setPersistentDomain(legacy, forName: domain)
        }
        return defaults
    }
}
