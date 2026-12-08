import Carbon

public enum ShortcutKeyPolicy {
    /// Navigation keys that are deliberate enough to use without a modifier.
    /// All other regular keys still require a modifier to avoid accidental recordings.
    private static let allowedBareKeyCodes: Set<UInt32> = [
        UInt32(kVK_Home),
        UInt32(kVK_PageUp),
        UInt32(kVK_PageDown),
        UInt32(kVK_End)
    ]

    public static func canUseWithoutModifiers(keyCode: UInt32) -> Bool {
        allowedBareKeyCodes.contains(keyCode)
    }
}
