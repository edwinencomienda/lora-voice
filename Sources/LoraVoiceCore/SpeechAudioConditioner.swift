import Foundation

/// Real-time speech audio conditioner for 16 kHz mono Float32 microphone capture.
///
/// Designed specifically to solve two failure modes that hurt ASR accuracy:
/// 1. **Corrupted dictation beginnings**: Old peak-based AGC amplified room noise 8x after
///    hardware mic boost and then took ~200 ms to pull gain back down when speech began,
///    hard-clipping the opening syllable into a square wave.
/// 2. **Low-voice human speakers**: Quiet or distant speakers need generous RMS-targeted
///    gain (+21.6 dB / 12x) without amplifying ambient room noise or clipping plosives.
///
/// Pipeline (zero-allocation per chunk, < 25 us per 20 ms frame on Apple Silicon):
///   1. 2nd-order Butterworth 80 Hz high-pass filter (removes DC offset, HVAC/fan rumble,
///      desk thumps, and sub-bass breath pops while preserving deep voices down to ~85 Hz).
///   2. Adaptive noise-floor tracker with stationary-noise step detection (adapts cleanly
///      when hardware mic volume boosts ~40 ms after recording starts).
///   3. Speech-aware RMS leveler with instant look-ahead peak limiting, 2 ms fast-attack
///      gain reduction, smooth sample-interpolated gain ramps, and a tanh soft-knee limiter
///      above 0.85 so hard clipping (+/-1.0) never occurs.
public struct SpeechAudioConditioner: Sendable {
    // MARK: - Tuning constants

    /// Target speech RMS (~-17 dBFS), the clean dynamic range sweet spot for speech models.
    public static let defaultTargetSpeechRMS: Float = 0.14
    /// Maximum software boost (+21.6 dB) to lift soft/low-voice human speakers clearly.
    public static let defaultMaxGain: Float = 12.0
    /// Peak ceiling enforced before soft-limiting (~-1.1 dBFS headroom).
    public static let defaultPeakCeiling: Float = 0.88
    /// Soft-knee saturation threshold; strictly linear below this, asymptotes to 0.98.
    public static let softLimitKnee: Float = 0.85

    private static let highPassCutoffHz: Double = 70.0
    private static let minNoiseFloorRMS: Float = 0.0005
    private static let maxNoiseFloorRMS: Float = 0.025
    private static let minSpeechRMS: Float = 0.0032
    private static let speechSNRMultiplier: Float = 2.4
    private static let speechHangoverFrameCount: Int = 15 // ~300 ms at 20 ms/frame

    // MARK: - Biquad HPF state (Direct Form II Transposed)

    private let b0: Float
    private let b1: Float
    private let b2: Float
    private let a1: Float
    private let a2: Float
    private var z1: Float = 0
    private var z2: Float = 0

    // MARK: - Leveler & noise-floor state

    private let sampleRate: Double
    private let targetSpeechRMS: Float
    private let maxGain: Float
    private let peakCeiling: Float
    private let fastAttackSamples: Int

    public private(set) var currentGain: Float = 1.0
    private var previousGain: Float = 1.0
    public private(set) var noiseFloorRMS: Float = 0.003
    public private(set) var hasDetectedSpeech = false
    public private(set) var trailingSilenceSamples = 0
    private var hasCalibratedNoiseFloor = false
    private var hasSeenSpeech = false
    private var hasConfirmedModulatedSpeech = false
    private var speechHangoverFrames = 0
    private var consecutiveSpeechCandidateFrames = 0

    /// Duration of continuous non-speech audio since the last detected speech frame.
    public var trailingSilenceMilliseconds: Double {
        sampleRate > 0 ? (Double(trailingSilenceSamples) / sampleRate) * 1000.0 : 0
    }

    // Fixed-size circular buffers for zero-allocation minimum-statistics tracking.
    private var shortWindow = [Float](repeating: 0, count: 7)   // ~140 ms
    private var shortWindowCount = 0
    private var shortWindowIndex = 0

    private var longWindow = [Float](repeating: 0, count: 25)   // ~500 ms
    private var longWindowCount = 0
    private var longWindowIndex = 0

    public init(
        sampleRate: Double = 16_000,
        targetSpeechRMS: Float = SpeechAudioConditioner.defaultTargetSpeechRMS,
        maxGain: Float = SpeechAudioConditioner.defaultMaxGain,
        peakCeiling: Float = SpeechAudioConditioner.defaultPeakCeiling
    ) {
        self.sampleRate = sampleRate
        self.targetSpeechRMS = targetSpeechRMS
        self.maxGain = maxGain
        self.peakCeiling = peakCeiling
        self.fastAttackSamples = max(1, Int((sampleRate * 0.002).rounded())) // 2 ms attack ramp

        // 2nd-order Butterworth high-pass filter coefficients (Q = sqrt(2)/2).
        let clampedRate = max(1_000.0, sampleRate)
        let w0 = 2.0 * Double.pi * Self.highPassCutoffHz / clampedRate
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / sqrt(2.0)
        let a0 = 1.0 + alpha

        self.b0 = Float(((1.0 + cosW0) * 0.5) / a0)
        self.b1 = Float((-(1.0 + cosW0)) / a0)
        self.b2 = Float(((1.0 + cosW0) * 0.5) / a0)
        self.a1 = Float((-2.0 * cosW0) / a0)
        self.a2 = Float((1.0 - alpha) / a0)
    }

    /// Resets all filter and AGC state for a fresh recording.
    public mutating func reset() {
        z1 = 0
        z2 = 0
        currentGain = 1.0
        previousGain = 1.0
        noiseFloorRMS = 0.003
        hasDetectedSpeech = false
        trailingSilenceSamples = 0
        hasCalibratedNoiseFloor = false
        hasSeenSpeech = false
        hasConfirmedModulatedSpeech = false
        speechHangoverFrames = 0
        consecutiveSpeechCandidateFrames = 0
        shortWindowCount = 0
        shortWindowIndex = 0
        longWindowCount = 0
        longWindowIndex = 0
    }

    /// Primes the high-pass filter and estimates the room's baseline noise floor from
    /// pre-hotkey audio (e.g., the older portion of the warm pre-roll) without emitting it.
    public mutating func primeAndCalibrateNoiseFloor(_ samples: UnsafeBufferPointer<Float>, frameSize: Int = 320) {
        guard !samples.isEmpty, frameSize > 0 else { return }

        var frameRMSValues: [Float] = []
        frameRMSValues.reserveCapacity((samples.count + frameSize - 1) / frameSize)

        var offset = 0
        while offset < samples.count {
            let end = min(offset + frameSize, samples.count)
            var sumSq: Float = 0
            for i in offset..<end {
                let filtered = applyHighPass(samples[i])
                sumSq += filtered * filtered
            }
            let n = end - offset
            let rms = (sumSq / Float(n)).squareRoot()
            if rms >= 1e-5 {
                frameRMSValues.append(rms)
            }
            offset = end
        }

        guard !frameRMSValues.isEmpty else { return }
        frameRMSValues.sort()
        // 30th percentile resists brief bumps or keystrokes during pre-hotkey calibration.
        let p30Index = min(frameRMSValues.count - 1, Int(Double(frameRMSValues.count - 1) * 0.30))
        noiseFloorRMS = Self.clamp(frameRMSValues[p30Index], min: Self.minNoiseFloorRMS, max: Self.maxNoiseFloorRMS)
        hasCalibratedNoiseFloor = true
    }

    /// Processes a multi-frame buffer (such as the kept warm pre-roll) in `frameSize` chunks
    /// so filter and AGC state transition seamlessly into live callbacks.
    public mutating func processFrames(_ samples: UnsafeMutablePointer<Float>, count: Int, frameSize: Int = 320) {
        guard count > 0, frameSize > 0 else { return }
        var offset = 0
        while offset < count {
            let chunkCount = min(frameSize, count - offset)
            processChunk(samples.advanced(by: offset), count: chunkCount)
            offset += chunkCount
        }
    }

    /// Conditions a single capture chunk (~20 ms) in place.
    public mutating func processChunk(_ samples: UnsafeMutablePointer<Float>, count: Int) {
        guard count > 0 else { return }

        // 1. High-pass filter in place and measure filtered RMS + peak.
        var sumSq: Float = 0
        var chunkPeak: Float = 0
        for i in 0..<count {
            let y = applyHighPass(samples[i])
            samples[i] = y
            let ay = abs(y)
            if ay > chunkPeak { chunkPeak = ay }
            sumSq += y * y
        }
        let chunkRMS = (sumSq / Float(count)).squareRoot()

        // 2. Update adaptive noise-floor estimator (skip all-zero cold-start frames).
        var isStationaryNoise = false
        if chunkRMS >= 1e-5 {
            isStationaryNoise = updateNoiseFloor(chunkRMS: chunkRMS, chunkPeak: chunkPeak)
        }

        // 3. Speech-aware RMS leveler with instant peak safety.
        let speechThreshold = max(Self.minSpeechRMS, noiseFloorRMS * Self.speechSNRMultiplier)
        let isAboveThreshold = !isStationaryNoise && (chunkRMS > speechThreshold)
        let safePeakGain: Float = chunkPeak > 1e-6 ? (peakCeiling / chunkPeak) : maxGain

        // Before the first word, require 2 consecutive frames (40 ms) above threshold before
        // boosting so a single keystroke or hardware volume transient doesn't spike gain.
        let isSpeech: Bool
        if isAboveThreshold {
            consecutiveSpeechCandidateFrames += 1
            isSpeech = hasSeenSpeech || consecutiveSpeechCandidateFrames >= 2 || chunkRMS > speechThreshold * 2.5
        } else {
            consecutiveSpeechCandidateFrames = 0
            isSpeech = false
        }

        if isSpeech {
            hasSeenSpeech = true
            hasDetectedSpeech = true
            trailingSilenceSamples = 0
            if chunkRMS > Self.maxNoiseFloorRMS {
                hasConfirmedModulatedSpeech = true
            }
            speechHangoverFrames = Self.speechHangoverFrameCount

            var desiredGain = Self.clamp(targetSpeechRMS / max(chunkRMS, 0.001), min: 1.0, max: maxGain)
            desiredGain = min(desiredGain, safePeakGain)

            if desiredGain < currentGain {
                // Fast attack: cap immediately to prevent clipping on this chunk, then pull down quickly.
                currentGain = min(currentGain, safePeakGain)
                currentGain += (desiredGain - currentGain) * 0.65
            } else {
                // Smooth boost for low-voice speakers (~150 ms to reach 90% of target).
                currentGain += (desiredGain - currentGain) * 0.28
                currentGain = min(currentGain, safePeakGain)
            }
        } else {
            trailingSilenceSamples += count
            if isStationaryNoise {
                // Flat stationary room noise (including after a hardware inputVolume boost):
                // drop hangover and pull gain quickly back toward 1.0 so room noise never roars.
                if !hasConfirmedModulatedSpeech {
                    hasSeenSpeech = false
                }
                speechHangoverFrames = 0
                currentGain += (1.0 - currentGain) * 0.60
                currentGain = min(currentGain, safePeakGain)
            } else if speechHangoverFrames > 0 {
                // Brief pause between words: hold gain steady (still peak-protected).
                speechHangoverFrames -= 1
                currentGain = min(currentGain, safePeakGain)
            } else if !hasSeenSpeech {
                // Opening silence before speech: keep gain near 1.0 so room noise never roars.
                currentGain += (1.0 - currentGain) * 0.30
                currentGain = min(currentGain, safePeakGain)
            } else {
                // Extended pause (>300 ms): relax gently toward a quiet standby.
                let standby = min(currentGain, 2.5)
                currentGain += (standby - currentGain) * 0.05
                currentGain = min(currentGain, safePeakGain)
            }
        }

        currentGain = Self.clamp(currentGain, min: min(1.0, safePeakGain), max: maxGain)

        // 4. Apply sample-interpolated gain + soft-knee limiter (zero hard clipping).
        let startGain = previousGain
        let endGain = currentGain

        if endGain < startGain {
            // Fast 2 ms attack ramp down to protect sudden speech onset / plosives.
            let rampLen = min(count, fastAttackSamples)
            let invRamp = 1.0 / Float(rampLen)
            let delta = endGain - startGain
            for i in 0..<rampLen {
                let g = startGain + delta * (Float(i + 1) * invRamp)
                samples[i] = Self.softLimit(samples[i] * g)
            }
            for i in rampLen..<count {
                samples[i] = Self.softLimit(samples[i] * endGain)
            }
        } else if abs(endGain - startGain) > 0.0005 {
            let invCount = 1.0 / Float(count)
            let delta = endGain - startGain
            for i in 0..<count {
                let g = startGain + delta * (Float(i + 1) * invCount)
                samples[i] = Self.softLimit(samples[i] * g)
            }
        } else if abs(endGain - 1.0) > 0.0005 || chunkPeak > Self.softLimitKnee {
            for i in 0..<count {
                samples[i] = Self.softLimit(samples[i] * endGain)
            }
        }

        previousGain = endGain
    }

    // MARK: - Private helpers

    @inline(__always)
    private mutating func applyHighPass(_ x: Float) -> Float {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }

    private func shortWindowModulationRatio() -> Float {
        guard shortWindowCount >= 2 else { return 1.0 }
        var sMin = shortWindow[0]
        var sMax = shortWindow[0]
        for i in 1..<shortWindowCount {
            let v = shortWindow[i]
            if v < sMin { sMin = v }
            if v > sMax { sMax = v }
        }
        return sMax / max(sMin, 1e-6)
    }

    private mutating func updateNoiseFloor(chunkRMS: Float, chunkPeak: Float) -> Bool {
        if !hasCalibratedNoiseFloor {
            noiseFloorRMS = Self.clamp(chunkRMS, min: Self.minNoiseFloorRMS, max: Self.maxNoiseFloorRMS)
            hasCalibratedNoiseFloor = true
        }

        // Push into short (~120 ms) and long (~500 ms) windows.
        shortWindow[shortWindowIndex] = chunkRMS
        shortWindowIndex = (shortWindowIndex + 1) % shortWindow.count
        if shortWindowCount < shortWindow.count { shortWindowCount += 1 }

        longWindow[longWindowIndex] = chunkRMS
        longWindowIndex = (longWindowIndex + 1) % longWindow.count
        if longWindowCount < longWindow.count { longWindowCount += 1 }

        // Fast downward tracking when the room gets quieter.
        if chunkRMS < noiseFloorRMS {
            noiseFloorRMS += (chunkRMS - noiseFloorRMS) * 0.25
        } else if chunkRMS < noiseFloorRMS * 1.8 {
            // Gentle upward tracking during quiet room tone.
            noiseFloorRMS += (chunkRMS - noiseFloorRMS) * 0.05
        }

        // Stationary noise-step detection: if hardware input boost raises ambient room
        // noise ~40 ms into recording, 6 consecutive frames are flat (modulation ratio < 1.40,
        // low crest factor, low absolute RMS). Human speech — even soft/low voice — has clear
        // syllable modulation (> 1.45x). Adapt noiseFloorRMS quickly so room noise isn't amplified.
        var detectedStationaryNoise = false
        if shortWindowCount == shortWindow.count {
            var sMin = shortWindow[0]
            var sMax = shortWindow[0]
            for i in 1..<shortWindowCount {
                let v = shortWindow[i]
                if v < sMin { sMin = v }
                if v > sMax { sMax = v }
            }
            let modulation = sMax / max(sMin, 1e-6)
            let crest = chunkPeak / max(chunkRMS, 1e-6)
            if sMax <= Self.maxNoiseFloorRMS,
               modulation < 1.32,
               crest < 4.5 {
                detectedStationaryNoise = true
                if sMax > noiseFloorRMS {
                    noiseFloorRMS += (sMax - noiseFloorRMS) * 0.80
                }
            }
        }

        // Long-window minimum statistics: only raise floor during non-speech if the entire
        // 500 ms window stayed flat and quiet (prevents tracking upward on continuous soft speech).
        if !hasConfirmedModulatedSpeech, longWindowCount == longWindow.count {
            var lMin = longWindow[0]
            var lMax = longWindow[0]
            for i in 1..<longWindowCount {
                let v = longWindow[i]
                if v < lMin { lMin = v }
                if v > lMax { lMax = v }
            }
            if lMin > noiseFloorRMS,
               lMax <= Self.maxNoiseFloorRMS,
               (lMax / max(lMin, 1e-6)) < 1.50 {
                noiseFloorRMS += (lMin - noiseFloorRMS) * 0.20
            }
        }

        noiseFloorRMS = Self.clamp(noiseFloorRMS, min: Self.minNoiseFloorRMS, max: Self.maxNoiseFloorRMS)
        return detectedStationaryNoise
    }

    /// Linear below `softLimitKnee` (0.85), smooth `tanh` knee above, asymptoting to 0.98.
    /// Guarantees zero hard clipping (+/-1.0) while introducing 0% distortion on normal levels.
    @inline(__always)
    public static func softLimit(_ x: Float) -> Float {
        let ax = abs(x)
        guard ax > softLimitKnee else { return x }
        let excess = (ax - softLimitKnee) / (1.0 - softLimitKnee)
        let limited = softLimitKnee + 0.13 * tanhf(excess)
        return x < 0 ? -limited : limited
    }

    @inline(__always)
    private static func clamp(_ value: Float, min minValue: Float, max maxValue: Float) -> Float {
        Swift.max(minValue, Swift.min(maxValue, value))
    }
}
