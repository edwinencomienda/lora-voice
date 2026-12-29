/// Keep the complete tail through speech and brief gaps. With three or four
/// consecutive quiet 20 ms frames, taper only the standard 25 ms portion.
/// Preserve any extra padding configured for a slow microphone.
public enum RecordingTail {
    /// Bluetooth HFP/SCO audio carries ~60–120 ms of wireless + daemon transport latency,
    /// so stopping right after speech needs a slightly longer drain than a wired mic.
    public static let bluetoothTransportFloorMilliseconds = 100

    public static func waitMilliseconds(setting: Int, trailingSilence: Double?, isBluetooth: Bool = false) -> Int {
        let base = (isBluetooth && setting > 0) ? max(setting, bluetoothTransportFloorMilliseconds) : setting
        guard let silence = trailingSilence, silence >= 60 else { return base }
        if silence >= 100 { return 0 }
        let reduction = silence >= 80 ? 15 : 5
        let taperSpan = isBluetooth ? base : min(base, 25)
        return base - taperSpan * reduction / 25
    }
}
