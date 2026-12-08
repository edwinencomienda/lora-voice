import Foundation

public enum ShortcutMode: String, CaseIterable {
    case toggle, hold, auto

    public var displayName: String { rawValue.capitalized }

    /// Auto treats releases sooner than this as taps; longer presses are holds.
    public static let holdThreshold: TimeInterval = 0.3

    /// CGEvent timestamps use monotonic nanoseconds and reflect when input occurred,
    /// even if recording startup delays delivery of the release event.
    public static func elapsedSeconds(from start: UInt64, to end: UInt64) -> TimeInterval {
        guard end >= start else { return 0 }
        return TimeInterval(end - start) / 1_000_000_000
    }

    public func shouldStopOnRelease(after duration: TimeInterval) -> Bool {
        switch self {
        case .toggle: return false
        case .hold: return true
        case .auto: return duration >= Self.holdThreshold
        }
    }
}
