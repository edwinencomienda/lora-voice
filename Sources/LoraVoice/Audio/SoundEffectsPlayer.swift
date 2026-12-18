@preconcurrency import AVFoundation
import Foundation

/// Plays the start/stop recording cues through a single, always-running `AVAudioEngine`.
///
/// macOS powers down the audio output device when nothing has played for a while. The old
/// `AVAudioPlayer.play(atTime:)` approach would return success on a cold device but emit silence,
/// because the scheduled instant elapsed while Core Audio was still spinning the device up — the
/// classic "first cue after idle is silent, then it works for a bit" bug.
///
/// Here the engine runs for the whole app lifetime, so the output device stays warm and a buffer
/// scheduled on the player node is *held* until the device renders it — it can never be dropped.
final class SoundEffectsPlayer {
    private let settings: AppSettings

    /// All engine/scheduling work is serialized on a user-interactive queue so a cue never waits
    /// behind main-thread window layout, icon loading, or SwiftUI updates.
    private let audioQueue = DispatchQueue(label: "com.loravoice.sound-effects", qos: .userInteractive)

    private let engine = AVAudioEngine()
    private let playerNode = AVAudioPlayerNode()
    /// Single processing format for the player node so every decoded cue shares one connection.
    private let canonicalFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 2)!

    /// Decoded cues converted to `canonicalFormat`, keyed by "name.ext". Decoding once at prewarm
    /// keeps playback allocation- and decode-free.
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var isGraphConfigured = false
    private var configChangeObserver: NSObjectProtocol?

    init(settings: AppSettings) {
        self.settings = settings
        // The default output device can change at any time (headphones, AirPods, displays). When it
        // does, AVAudioEngine stops and its connections need rebuilding — reconnect and restart.
        configChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: engine,
            queue: nil
        ) { [weak self] _ in
            self?.handleConfigurationChange()
        }
    }

    deinit {
        if let configChangeObserver {
            NotificationCenter.default.removeObserver(configChangeObserver)
        }
        audioQueue.sync {
            playerNode.stop()
            engine.stop()
            buffers.removeAll()
        }
    }

    /// Decode every cue and start the engine so the first recording's feedback is instant.
    func prewarm() {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.loadAllBuffers()
            self.startEngineIfNeeded()
        }
    }

    /// Plays the start cue. `onFinished` fires on the main thread the instant the cue's audio has
    /// actually finished playing back through the output device — not an estimated duration.
    func playStart(onFinished: (() -> Void)? = nil) {
        playCue(.start, set: settings.soundEffectSet, onFinished: onFinished)
    }

    func playCue(_ cue: SoundEffectSet.Cue, set: SoundEffectSet, onFinished: (() -> Void)? = nil) {
        guard let resource = set.resource(cue) else {
            Self.fireOnMain(onFinished)
            return
        }
        play(resource, volume: Float(settings.soundVolume), onFinished: onFinished)
    }

    // MARK: - Playback

    private func play(_ resource: (name: String, ext: String), volume: Float, onFinished: (() -> Void)? = nil) {
        audioQueue.async { [weak self] in
            guard let self, let buffer = self.buffer(for: resource) else {
                Self.fireOnMain(onFinished)
                return
            }
            self.startEngineIfNeeded()
            guard self.engine.isRunning else {
                Self.fireOnMain(onFinished)
                return
            }

            self.playerNode.volume = volume
            // `.interrupts` replaces any in-flight cue so a rapid start→stop never overlaps.
            // `.dataPlayedBack` calls back only once the buffer has been rendered out the device.
            self.playerNode.scheduleBuffer(buffer, at: nil, options: [.interrupts], completionCallbackType: .dataPlayedBack) { _ in
                Self.fireOnMain(onFinished)
            }
            if !self.playerNode.isPlaying {
                self.playerNode.play()
            }
        }
    }

    private static func fireOnMain(_ block: (() -> Void)?) {
        guard let block else { return }
        DispatchQueue.main.async(execute: block)
    }

    // MARK: - Engine

    private func configureGraphIfNeeded() {
        guard !isGraphConfigured else { return }
        engine.attach(playerNode)
        engine.connect(playerNode, to: engine.mainMixerNode, format: canonicalFormat)
        isGraphConfigured = true
    }

    private func startEngineIfNeeded() {
        configureGraphIfNeeded()
        guard !engine.isRunning else { return }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            NSLog("Failed to start sound effects engine: \(error.localizedDescription)")
        }
    }

    private func handleConfigurationChange() {
        audioQueue.async { [weak self] in
            guard let self else { return }
            self.configureGraphIfNeeded()
            // Rebuild the connection: a config change can invalidate the mixer's format.
            self.engine.connect(self.playerNode, to: self.engine.mainMixerNode, format: self.canonicalFormat)
            self.startEngineIfNeeded()
        }
    }

    // MARK: - Loading

    private func loadAllBuffers() {
        for set in SoundEffectSet.allCases {
            for cue in SoundEffectSet.Cue.allCases {
                if let resource = set.resource(cue) { _ = buffer(for: resource) }
            }
        }
    }

    private func buffer(for resource: (name: String, ext: String)) -> AVAudioPCMBuffer? {
        let key = "\(resource.name).\(resource.ext)"
        if let existing = buffers[key] { return existing }
        guard let buffer = loadBuffer(for: resource) else { return nil }
        let trimmed = trimmedTrailingSilence(buffer)
        buffers[key] = trimmed
        return trimmed
    }

    private func loadBuffer(for resource: (name: String, ext: String)) -> AVAudioPCMBuffer? {
        let key = "\(resource.name).\(resource.ext)"
        guard let url = Bundle.loraVoiceResources.url(forResource: resource.name, withExtension: resource.ext,
                                                       subdirectory: "Resources/Sounds") else {
            NSLog("Missing sound effect: \(key)")
            return nil
        }
        guard let file = try? AVAudioFile(forReading: url) else {
            NSLog("Failed to open sound effect: \(key)")
            return nil
        }

        let sourceFormat = file.processingFormat
        let frameCount = AVAudioFrameCount(file.length)
        guard frameCount > 0,
              let sourceBuffer = AVAudioPCMBuffer(pcmFormat: sourceFormat, frameCapacity: frameCount) else {
            NSLog("Failed to allocate buffer for sound effect: \(key)")
            return nil
        }
        do {
            try file.read(into: sourceBuffer)
        } catch {
            NSLog("Failed to read sound effect \(key): \(error.localizedDescription)")
            return nil
        }

        if sourceFormat == canonicalFormat {
            return sourceBuffer
        }
        return convert(sourceBuffer, key: key)
    }

    /// Drop trailing silence so the cue (and its "finished playing" callback) ends right after the
    /// audible part. Some bundled cues carry over a second of silence after the beep, which would
    /// otherwise delay anything keyed off playback finishing (e.g. ducking system volume).
    private func trimmedTrailingSilence(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer {
        guard let channels = buffer.floatChannelData else { return buffer }
        let channelCount = Int(buffer.format.channelCount)
        let frameLength = Int(buffer.frameLength)
        guard frameLength > 0 else { return buffer }

        // Scale the silence threshold to the cue's own peak level.
        var peak: Float = 0
        for ch in 0..<channelCount {
            let samples = channels[ch]
            for i in 0..<frameLength { peak = max(peak, abs(samples[i])) }
        }
        guard peak > 0 else { return buffer }
        let threshold = peak * 0.02

        var lastAudible = 0
        for ch in 0..<channelCount {
            let samples = channels[ch]
            for i in 0..<frameLength where abs(samples[i]) > threshold {
                lastAudible = max(lastAudible, i)
            }
        }

        // Keep a short tail so the decay isn't clipped.
        let padding = Int(buffer.format.sampleRate * 0.03)
        buffer.frameLength = AVAudioFrameCount(min(frameLength, lastAudible + padding + 1))
        return buffer
    }

    /// Resample/remix a decoded cue into `canonicalFormat` so it matches the player node connection.
    private func convert(_ sourceBuffer: AVAudioPCMBuffer, key: String) -> AVAudioPCMBuffer? {
        guard let converter = AVAudioConverter(from: sourceBuffer.format, to: canonicalFormat) else {
            NSLog("Failed to create converter for sound effect: \(key)")
            return nil
        }
        let ratio = canonicalFormat.sampleRate / sourceBuffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(sourceBuffer.frameLength) * ratio) + 1024
        guard let outBuffer = AVAudioPCMBuffer(pcmFormat: canonicalFormat, frameCapacity: capacity) else {
            NSLog("Failed to allocate output buffer for sound effect: \(key)")
            return nil
        }

        var didProvideInput = false
        var conversionError: NSError?
        let status = converter.convert(to: outBuffer, error: &conversionError) { _, outStatus in
            if didProvideInput {
                outStatus.pointee = .endOfStream
                return nil
            }
            didProvideInput = true
            outStatus.pointee = .haveData
            return sourceBuffer
        }
        if status == .error {
            NSLog("Failed to convert sound effect \(key): \(conversionError?.localizedDescription ?? "unknown")")
            return nil
        }
        return outBuffer
    }
}
