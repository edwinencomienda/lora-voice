/// Keep the complete tail through speech and brief gaps. With three or four
/// consecutive quiet 20 ms frames, taper only the standard 25 ms portion.
/// Preserve any extra padding configured for a slow microphone.
public enum RecordingTail {
    public static func waitMilliseconds(setting: Int, trailingSilence: Double?) -> Int {
        guard let silence = trailingSilence, silence >= 60 else { return setting }
        if silence >= 100 { return 0 }
        let reduction = silence >= 80 ? 15 : 5
        return setting - min(setting, 25) * reduction / 25
    }
}
