import Foundation

/// Display only. The recorder sends and saves the original audio regardless of this value.
public enum WaveformLevel {
    public static func amplitude(rms: Float, conditioner: SpeechAudioConditioner?) -> Double {
        // Check the current frame, not just whether the recording ever contained
        // speech. The conditioner can hold gain through a pause between words.
        if let conditioner, !conditioner.hasDetectedSpeech || conditioner.trailingSilenceSamples > 0 {
            return 0
        }
        // Without auto gain the raw microphone signal usually has less headroom
        // above the noise floor. Give it a shorter range while keeping a quiet zone.
        let floor: Float = 0.006
        let fullScale: Float = conditioner == nil ? 0.10 : 0.21
        return Double(min(1, max(0, (rms - floor) / (fullScale - floor))))
    }

    /// Neighbors crest on opposite beats. A slower wave moves the strongest
    /// accent along the row, even when the speaker sustains a steady vowel.
    public static func barHeight(index: Int, level: Double, time: Double) -> Double {
        let phase = Double(index)
        let beat = sin(time * 10 + phase * 0.42) * (index.isMultiple(of: 2) ? -1 : 1)
        let accent = sin(phase * 1.53 - time * 5)
        return 3 + 13 * level * (0.70 + 0.20 * beat + 0.10 * accent)
    }
}
