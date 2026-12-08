@preconcurrency import AVFoundation
import Foundation

/// A finished recording, carried as in-memory PCM bytes so transcription never has to read the
/// audio back from disk. The WAV file is still persisted (in the background) for history and
/// playback — see `AudioRecorder.stop()`.
struct RecordedAudio: Sendable {
    /// Raw 16 kHz mono Float32 PCM bytes, kept in its native `Data` buffer so stopping a live
    /// recording does not copy megabytes into `[Float]` unless a batch consumer asks for `samples`.
    private let pcmFloat32Data: Data
    let sampleRate: Double
    /// Where the WAV is being written; used for history and playback.
    let fileURL: URL
    private let persistTask: Task<Void, Error>

    init(pcmFloat32Data: Data, sampleRate: Double, fileURL: URL, persistTask: Task<Void, Error>) {
        self.pcmFloat32Data = pcmFloat32Data
        self.sampleRate = sampleRate
        self.fileURL = fileURL
        self.persistTask = persistTask
    }

    init(samples: [Float], sampleRate: Double, fileURL: URL, persistTask: Task<Void, Error>) {
        self.pcmFloat32Data = samples.withUnsafeBytes { Data($0) }
        self.sampleRate = sampleRate
        self.fileURL = fileURL
        self.persistTask = persistTask
    }

    /// 16 kHz mono Float32 samples, materialized on demand for consumers that need `[Float]`.
    var samples: [Float] {
        pcmFloat32Data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    var sampleCount: Int {
        pcmFloat32Data.count / MemoryLayout<Float>.size
    }

    var duration: TimeInterval {
        sampleRate > 0 ? Double(sampleCount) / sampleRate : 0
    }

    /// In-memory WAV bytes (IEEE float, mono) — lets network/file consumers avoid reading the
    /// persisted file back from disk.
    func wavData() -> Data {
        WAVEncoder.encode(pcmFloat32: pcmFloat32Data, sampleRate: sampleRate)
    }

    /// In-memory WAV bytes as signed 16-bit PCM. Some cloud APIs reject IEEE-float WAVs.
    func pcm16WavData() -> Data {
        WAVEncoder.encodePCM16(pcmFloat32: pcmFloat32Data, sampleRate: sampleRate)
    }

    /// Block until the recording has been written to `fileURL`. Transcription uses the in-memory
    /// samples, so it never needs to wait on disk.
    func ensurePersisted() async throws {
        try await persistTask.value
    }
}

/// Builds mono WAV bytes for 16 kHz audio. The default is IEEE-float (used for saved recordings);
/// AssemblyAI uploads use the PCM16 variant.
enum WAVEncoder {
    /// 16-bit little-endian PCM from normalized Float samples — the format streamed to
    /// AssemblyAI Dictation while recording.
    static func pcm16LE(_ samples: [Float]) -> Data {
        let count = samples.count
        guard count > 0 else { return Data() }
        var data = Data(count: count * MemoryLayout<Int16>.size)
        data.withUnsafeMutableBytes { rawOut in
            guard let out = rawOut.bindMemory(to: Int16.self).baseAddress else { return }
            samples.withUnsafeBufferPointer { input in
                guard let src = input.baseAddress else { return }
                for index in 0..<count {
                    let clamped = max(-1.0 as Float, min(1.0 as Float, src[index]))
                    out[index] = Int16((clamped * 32767.0).rounded()).littleEndian
                }
            }
        }
        return data
    }

    static func encode(samples: [Float], sampleRate: Double) -> Data {
        let pcm = samples.withUnsafeBytes { Data($0) }
        return encode(pcmFloat32: pcm, sampleRate: sampleRate)
    }

    static func encode(pcmFloat32 pcm: Data, sampleRate: Double) -> Data {
        wav(pcm: pcm, sampleRate: sampleRate, audioFormat: 3, bitsPerSample: 32)
    }

    static func encodePCM16(samples: [Float], sampleRate: Double) -> Data {
        let pcm = pcm16LE(samples)
        return wav(pcm: pcm, sampleRate: sampleRate, audioFormat: 1, bitsPerSample: 16)
    }

    static func encodePCM16(pcmFloat32: Data, sampleRate: Double) -> Data {
        let count = pcmFloat32.count / MemoryLayout<Float>.size
        var pcm = Data(count: count * MemoryLayout<Int16>.size)
        if count > 0 {
            pcm.withUnsafeMutableBytes { rawOut in
                guard let out = rawOut.bindMemory(to: Int16.self).baseAddress else { return }
                pcmFloat32.withUnsafeBytes { rawIn in
                    guard let src = rawIn.bindMemory(to: Float.self).baseAddress else { return }
                    for index in 0..<count {
                        let clamped = max(-1.0 as Float, min(1.0 as Float, src[index]))
                        out[index] = Int16((clamped * 32767.0).rounded()).littleEndian
                    }
                }
            }
        }
        return wav(pcm: pcm, sampleRate: sampleRate, audioFormat: 1, bitsPerSample: 16)
    }

    private static func wav(pcm: Data, sampleRate: Double, audioFormat: UInt16, bitsPerSample: UInt16) -> Data {
        let bytesPerFrame = UInt32(bitsPerSample / 8)
        var wav = Data(capacity: 44 + pcm.count)
        wav.appendString("RIFF")
        wav.appendUInt32LE(UInt32(36 + pcm.count))
        wav.appendString("WAVE")
        wav.appendString("fmt ")
        wav.appendUInt32LE(16)
        wav.appendUInt16LE(audioFormat)
        wav.appendUInt16LE(1)   // mono
        wav.appendUInt32LE(UInt32(sampleRate))
        wav.appendUInt32LE(UInt32(sampleRate) * bytesPerFrame)
        wav.appendUInt16LE(UInt16(bytesPerFrame))
        wav.appendUInt16LE(bitsPerSample)
        wav.appendString("data")
        wav.appendUInt32LE(UInt32(pcm.count))
        wav.append(pcm)
        return wav
    }
}
