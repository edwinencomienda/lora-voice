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

    /// The height one bar is pulled toward. Each bar swings at its own pace;
    /// with no voice every bar rests as a dot.
    public static func barTarget(index: Int, level: Double, time: Double) -> Double {
        let swing = abs(sin(time * (4 + Double(index % 4) * 1.3) + Double(index) * 2.1))
        return SpringBar.restingHeight + 15 * level * (0.45 + 0.55 * swing)
    }
}

/// Display-only spring: a bar rises fast, overshoots a little and settles softly.
public struct SpringBar {
    public static let restingHeight = 5.0
    private var position = restingHeight
    private var velocity = 0.0

    public var height: Double { min(24, max(Self.restingHeight, position)) }

    public init() {}

    public mutating func advance(toward target: Double, by elapsed: Double) {
        // Small fixed steps keep the spring stable if a frame arrives late.
        var remaining = min(max(elapsed, 0), 0.05)
        while remaining > 0 {
            let step = min(remaining, 1.0 / 120)
            velocity += ((target - position) * 260 - velocity * 20) * step
            position += velocity * step
            remaining -= step
        }
    }
}
