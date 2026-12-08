import XCTest
import LightWhisperCore

final class SpeechAudioConditionerTests: XCTestCase {
    private let sampleRate = 16_000.0
    private let frameSize = 320 // 20 ms at 16 kHz

    // MARK: - Helpers

    /// Reference implementation of the previous peak-based AGC for A/B benchmarking.
    private struct LegacyAGC {
        var gain: Float = 1
        var envelope: Float = 0

        mutating func process(_ samples: inout [Float]) {
            var offset = 0
            while offset < samples.count {
                let end = min(offset + 320, samples.count)
                var peak: Float = 0
                for i in offset..<end { peak = max(peak, abs(samples[i])) }
                envelope = max(peak, envelope * 0.95)
                if envelope > 0.01 {
                    let desired = min(8.0, max(1.0, 0.7 / envelope))
                    gain += (desired - gain) * 0.2
                }
                if gain > 1.001 {
                    for i in offset..<end {
                        samples[i] = max(-1, min(1, samples[i] * gain))
                    }
                }
                offset = end
            }
        }
    }

    private func deterministicNoise(count: Int, rms targetRMS: Float, seed: UInt64 = 42) -> [Float] {
        var state = seed
        var out = [Float](repeating: 0, count: count)
        var sumSq: Double = 0
        for i in 0..<count {
            // Simple LCG uniform [-1, 1] -> approximate Gaussian via sum of 3 uniforms.
            var acc: Double = 0
            for _ in 0..<3 {
                state = state &* 6364136223846793005 &+ 1442695040888963407
                let u = Double((state >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF) * 2.0 - 1.0
                acc += u
            }
            out[i] = Float(acc)
            sumSq += acc * acc
        }
        let currentRMS = Float((sumSq / Double(max(1, count))).squareRoot())
        let scale = currentRMS > 0 ? targetRMS / currentRMS : 0
        for i in 0..<count { out[i] *= scale }
        return out
    }

    /// Generates a synthetic speech-like harmonic vowel burst (fundamental + formants + envelope).
    private func syntheticSpeech(
        durationSeconds: Double,
        fundamentalHz: Double = 140.0,
        targetRMS: Float
    ) -> [Float] {
        let count = Int(durationSeconds * sampleRate)
        var out = [Float](repeating: 0, count: count)
        var sumSq: Double = 0
        for i in 0..<count {
            let t = Double(i) / sampleRate
            // Speech-like syllable amplitude modulation (~4 Hz) + harmonic series.
            let mod = 0.65 + 0.35 * sin(2.0 * .pi * 4.0 * t)
            let s = sin(2.0 * .pi * fundamentalHz * t)
                + 0.7 * sin(2.0 * .pi * (fundamentalHz * 2.0) * t)
                + 0.5 * sin(2.0 * .pi * (fundamentalHz * 3.0) * t)
                + 0.3 * sin(2.0 * .pi * (fundamentalHz * 5.0) * t)
            let val = s * mod
            out[i] = Float(val)
            sumSq += val * val
        }
        let currentRMS = Float((sumSq / Double(max(1, count))).squareRoot())
        let scale = currentRMS > 0 ? targetRMS / currentRMS : 0
        for i in 0..<count { out[i] *= scale }
        return out
    }

    private func rms(_ slice: ArraySlice<Float>) -> Float {
        guard !slice.isEmpty else { return 0 }
        var sum: Double = 0
        for x in slice { sum += Double(x) * Double(x) }
        return Float((sum / Double(slice.count)).squareRoot())
    }

    private func clippedCount(_ slice: ArraySlice<Float>) -> Int {
        slice.reduce(0) { $0 + (abs($1) >= 0.999 ? 1 : 0) }
    }

    // MARK: - Tests

    func testOpeningWordAfterHardwareBoostNeverClipsAndKeepsNoiseQuiet() {
        // Reproduces the exact warm-mic sequence seen in production recordings:
        //   0.70s calibration pre-roll (quiet room, unboosted: rms=0.002)
        //   0.30s kept pre-roll (quiet room, unboosted: rms=0.002)
        //   0.04s live before hardware boost takes effect (rms=0.002)
        //   0.46s live after inputVolume.boost() raises room noise 5x (rms=0.010)
        //   0.60s first spoken word (rms=0.18, peak ~0.45)
        let calibration = deterministicNoise(count: 11_200, rms: 0.002, seed: 1)
        let keptPreRoll = deterministicNoise(count: 4_800, rms: 0.002, seed: 2)
        let preBoost = deterministicNoise(count: 640, rms: 0.002, seed: 3)
        let boostedNoise = deterministicNoise(count: 7_360, rms: 0.010, seed: 4)
        let firstWord = syntheticSpeech(durationSeconds: 0.60, fundamentalHz: 135, targetRMS: 0.18)

        // New conditioner path
        var conditioner = SpeechAudioConditioner(sampleRate: sampleRate)
        calibration.withUnsafeBufferPointer {
            conditioner.primeAndCalibrateNoiseFloor($0, frameSize: frameSize)
        }
        var newOut = keptPreRoll + preBoost + boostedNoise + firstWord
        newOut.withUnsafeMutableBufferPointer { buf in
            conditioner.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }

        // Legacy AGC path (runs once on whole pre-roll, then 20ms chunks)
        var legacy = LegacyAGC()
        var legacyLive = preBoost + boostedNoise + firstWord
        legacy.process(&legacyLive)
        let legacyOut = keptPreRoll + legacyLive

        // Measure settled pre-speech noise after the 140ms stationary-noise step adaptation.
        let noiseStart = keptPreRoll.count + preBoost.count + 2560 // +160ms after boost
        let noiseEnd = keptPreRoll.count + preBoost.count + boostedNoise.count
        let wordStart = noiseEnd
        let wordEnd = newOut.count

        let legacyClips = clippedCount(legacyOut[wordStart..<wordEnd])
        let newClips = clippedCount(newOut[wordStart..<wordEnd])
        let legacyNoiseRMS = rms(legacyOut[noiseStart..<noiseEnd])
        let newNoiseRMS = rms(newOut[noiseStart..<noiseEnd])
        let legacyWordRMS = rms(legacyOut[wordStart..<wordEnd])
        let newWordRMS = rms(newOut[wordStart..<wordEnd])

        print(String(
            format: "[Benchmark] Opening-word onset: Legacy clips=%d, noiseRMS=%.4f, wordRMS=%.4f | New clips=%d, noiseRMS=%.4f (%.1fx quieter), wordRMS=%.4f",
            legacyClips, legacyNoiseRMS, legacyWordRMS, newClips, newNoiseRMS, legacyNoiseRMS / max(newNoiseRMS, 1e-6), newWordRMS
        ))

        // Legacy AGC suffered heavy hard-clipping and >6x noise explosion.
        XCTAssertGreaterThan(legacyClips, 50, "Expected legacy AGC to reproduce onset hard-clipping")
        XCTAssertGreaterThan(legacyNoiseRMS, 0.05, "Expected legacy AGC to reproduce noise floor explosion")

        // New conditioner: ZERO hard-clipped samples, quiet noise floor, clean loud first word.
        XCTAssertEqual(newClips, 0, "SpeechAudioConditioner must never hard-clip the opening word")
        XCTAssertLessThan(newNoiseRMS, legacyNoiseRMS * 0.25, "Settled pre-speech noise should be >4x quieter than legacy AGC")
        XCTAssertGreaterThan(newWordRMS, 0.10, "Opening word must stay strong and intelligible")
    }

    func testLowVoiceHumanSpeakerIsLiftedClearlyWithoutClipping() {
        // Quiet room (rms=0.0015), whisper-soft low-voice speaker (rms=0.008, ~95 Hz deep male voice).
        let calibration = deterministicNoise(count: 11_200, rms: 0.0015, seed: 10)
        let silence = deterministicNoise(count: 4_800, rms: 0.0015, seed: 11)
        let softSpeech = syntheticSpeech(durationSeconds: 1.0, fundamentalHz: 95, targetRMS: 0.008)

        var conditioner = SpeechAudioConditioner(sampleRate: sampleRate)
        calibration.withUnsafeBufferPointer {
            conditioner.primeAndCalibrateNoiseFloor($0, frameSize: frameSize)
        }
        var signal = silence + softSpeech
        signal.withUnsafeMutableBufferPointer { buf in
            conditioner.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }

        let silenceRMS = rms(signal[0..<silence.count])
        // Measure speech after the first 100 ms ramp.
        let speechRMS = rms(signal[(silence.count + 1600)..<signal.count])
        let clips = clippedCount(signal[0..<signal.count])

        // Compare against Legacy AGC on the same whisper-quiet 0.008 RMS low voice.
        var legacy = LegacyAGC()
        var legacySignal = silence + softSpeech
        legacy.process(&legacySignal)
        let legacySpeechRMS = rms(legacySignal[(silence.count + 1600)..<legacySignal.count])
        let legacySilenceRMS = rms(legacySignal[0..<silence.count])

        print(String(
            format: "[Benchmark] Low-voice (0.008 RMS, 95Hz): Legacy speechRMS=%.4f (%.1fx), silenceRMS=%.4f | New speechRMS=%.4f (%.1fx), silenceRMS=%.4f, clips=%d",
            legacySpeechRMS, legacySpeechRMS / 0.008, legacySilenceRMS, speechRMS, speechRMS / 0.008, silenceRMS, clips
        ))

        XCTAssertEqual(clips, 0)
        XCTAssertLessThan(silenceRMS, 0.003, "Quiet room silence must stay quiet")
        XCTAssertGreaterThan(speechRMS, 0.075, "Low-voice speaker (0.008 RMS) should be boosted >= 9x toward ASR sweet spot")
        XCTAssertGreaterThan(speechRMS / max(silenceRMS, 1e-6), 25.0, "Speech-to-silence contrast should be very high")
    }

    func testSuddenPlosiveAfterLowVoiceNeverClips() {
        let calibration = deterministicNoise(count: 11_200, rms: 0.0015, seed: 20)
        let softSpeech = syntheticSpeech(durationSeconds: 0.5, fundamentalHz: 120, targetRMS: 0.010)
        let loudPlosive = syntheticSpeech(durationSeconds: 0.2, fundamentalHz: 200, targetRMS: 0.35)

        var conditioner = SpeechAudioConditioner(sampleRate: sampleRate)
        calibration.withUnsafeBufferPointer {
            conditioner.primeAndCalibrateNoiseFloor($0, frameSize: frameSize)
        }
        var signal = softSpeech + loudPlosive
        signal.withUnsafeMutableBufferPointer { buf in
            conditioner.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }

        XCTAssertEqual(clippedCount(signal[0..<signal.count]), 0)
        let maxAbs = signal.map { abs($0) }.max() ?? 0
        XCTAssertLessThan(maxAbs, 0.985)
    }

    func testHighPassRemovesDCOffsetAndSubBassRumbleWhilePreservingSpeech() {
        let count = Int(1.0 * sampleRate)
        var rumbleAndDC = [Float](repeating: 0, count: count)
        var speechTone = [Float](repeating: 0, count: count)
        for i in 0..<count {
            let t = Double(i) / sampleRate
            // DC offset + 25 Hz desk rumble
            rumbleAndDC[i] = 0.08 + 0.05 * Float(sin(2.0 * .pi * 25.0 * t))
            // 250 Hz voice formant
            speechTone[i] = 0.14 * Float(sin(2.0 * .pi * 250.0 * t))
        }

        var c1 = SpeechAudioConditioner(sampleRate: sampleRate)
        rumbleAndDC.withUnsafeMutableBufferPointer { buf in
            c1.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }
        // Check second half after filter settles
        let remainingRumbleRMS = rms(rumbleAndDC[(count / 2)..<count])
        XCTAssertLessThan(remainingRumbleRMS, 0.008, "DC + 25 Hz rumble should be strongly attenuated")

        var c2 = SpeechAudioConditioner(sampleRate: sampleRate)
        speechTone.withUnsafeMutableBufferPointer { buf in
            c2.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }
        let preservedSpeechRMS = rms(speechTone[(count / 2)..<count])
        XCTAssertGreaterThan(preservedSpeechRMS, 0.09, "250 Hz speech energy must be preserved")
    }

    func testTrailingSilenceTrackingForSmartStopTail() {
        let calibration = deterministicNoise(count: 11_200, rms: 0.002, seed: 30)
        let speech = syntheticSpeech(durationSeconds: 0.40, fundamentalHz: 140, targetRMS: 0.10)
        let trailingSilence = deterministicNoise(count: 2_560, rms: 0.002, seed: 31) // 160 ms

        var conditioner = SpeechAudioConditioner(sampleRate: sampleRate)
        calibration.withUnsafeBufferPointer {
            conditioner.primeAndCalibrateNoiseFloor($0, frameSize: frameSize)
        }

        var speechBuf = speech
        speechBuf.withUnsafeMutableBufferPointer { buf in
            conditioner.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }
        XCTAssertTrue(conditioner.hasDetectedSpeech)
        XCTAssertEqual(conditioner.trailingSilenceMilliseconds, 0, accuracy: 25)

        var silenceBuf = trailingSilence
        silenceBuf.withUnsafeMutableBufferPointer { buf in
            conditioner.processFrames(buf.baseAddress!, count: buf.count, frameSize: frameSize)
        }
        XCTAssertGreaterThanOrEqual(conditioner.trailingSilenceMilliseconds, 100)
    }

    func testRealtimeProcessingSpeedBenchmark() {
        var conditioner = SpeechAudioConditioner(sampleRate: sampleRate)
        var frame = syntheticSpeech(durationSeconds: 0.02, fundamentalHz: 130, targetRMS: 0.02)
        let iterations = 5_000 // 100 seconds of audio

        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<iterations {
            frame.withUnsafeMutableBufferPointer { buf in
                conditioner.processChunk(buf.baseAddress!, count: buf.count)
            }
        }
        let elapsedSeconds = CFAbsoluteTimeGetCurrent() - start
        let usPerFrame = (elapsedSeconds / Double(iterations)) * 1_000_000.0
        print(String(format: "[Benchmark] SpeechAudioConditioner: %.2f us per 20ms frame (%.3f%% of real-time)", usPerFrame, (usPerFrame / 20_000.0) * 100.0))
        // Even in debug builds, 20 ms frame processing should stay well under 1 ms (<5% real-time).
        XCTAssertLessThan(usPerFrame, 1000.0)
    }
}
