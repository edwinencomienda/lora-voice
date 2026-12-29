import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import LoraVoiceCore
import SwiftUI

final class AudioRecorder {
    private struct PreparedQueue {
        let queue: AudioQueueRef
        let inputDeviceUID: String?
    }

    private struct WarmQueue {
        let queue: AudioQueueRef
        let inputDeviceUID: String?
    }

    struct CaptureDiagnostics {
        let isBluetooth: Bool
        let firstAudioMs: Double?
        let leadingZeroMs: Double
        let watchdogRebuilds: Int
    }

    private let status: RecordingStatus
    private(set) var isRecording = false
    private(set) var isCaptureSealed = false
    /// `"warm"`, `"prepared"`, or `"cold"` for the most recent `startCapture`.
    private(set) var lastStartPath = "cold"
    private(set) var lastCaptureDiagnostics: CaptureDiagnostics?
    var isCurrentCaptureBluetooth: Bool { monitoringBluetoothInput }
    private var currentFileURL: URL?
    private var cachedRecordingsDirectory: URL?
    private var queue: AudioQueueRef?
    private var preparedQueue: PreparedQueue?
    private var prepareGeneration = 0
    private var warmQueue: WarmQueue?

    func isWarm(for uid: String?) -> Bool {
        guard let warmQueue else { return false }
        return warmQueue.inputDeviceUID == uid
    }

    private var promotingWarmQueue: AudioQueueRef?
    private var warmExpiryWorkItem: DispatchWorkItem?
    private var activeInputDeviceUID: String?
    private var captureSession = 0
    private var captureRebuildAttempts = 0
    private var monitoringBluetoothInput = false
    private var capturedBufferCount = 0
    private var capturedPeak: Float = 0
    private var capturedMaxRMS: Float = 0
    private var captureRequestUptime: UInt64 = 0
    private var firstAudioUptime: UInt64?
    private var hasReceivedNonZeroAudio = false
    private var leadingZeroSampleCount = 0
    private var rawHasDetectedSpeech = false
    private var rawTrailingSilenceSamples = 0
    private let maxCaptureRebuildAttempts = 4
    private static let nonZeroSampleThreshold: Float = 1e-6
    private static let rawSpeechRMSThreshold: Float = 0.008
    private static let usableSignalPeak: Float = 0.0001
    private static let usableSignalRMS: Float = 0.003
    /// Total idle warm ring buffer kept so we can measure ambient room noise before the hotkey.
    private static let preRollDuration: TimeInterval = 1.0
    /// Audio prepended to the dictation itself (300 ms catches early speech onset without
    /// dragging a full second of pre-hotkey room noise or keystrokes into the transcript).
    private static let keptPreRollDuration: TimeInterval = 0.30
    private var audioData = Data()
    private var warmPreRoll = CappedSampleBuffer()
    private var pendingLiveSamples: [Float] = []
    private var isBufferingPendingLiveSamples = false
    private var lastLevelUpdateUptime: UInt64 = 0
    private static let minLevelUpdateIntervalNanos: UInt64 = 35_000_000
    private let audioLock = NSLock()
    /// Serializes CoreAudio queue creation and stop/dispose off the main thread so stopping or
    /// re-prewarming a microphone never stalls UI updates, live flush, or pasting.
    private let queueLifecycleQueue = DispatchQueue(label: "com.loravoice.audio-queue-lifecycle", qos: .userInitiated)
    let sampleRate: Double = 16_000

    /// Optional tap that receives each captured chunk of mono Float32 samples live while
    /// recording, for engines that transcribe during recording. Called on the CoreAudio
    /// capture thread — consumers must hop to their own context. Cleared on stop/cancel.
    private var onLiveSamples: (([Float]) -> Void)?

    // MARK: - Speech audio conditioning (HPF + adaptive AGC + soft limiter)
    //
    // Conditions captured audio before anything consumes it (transcription, live streaming,
    // level meter, saved WAV): removes sub-80 Hz rumble/DC, tracks the room noise floor so
    // background noise isn't amplified into a roar, lifts low-voice human speech up to +21.6 dB
    // toward a clean ASR target RMS, and uses instant peak limiting + soft-knee saturation so
    // opening syllables never hard-clip.
    private var autoGainEnabled = false
    private var audioConditioner = SpeechAudioConditioner(sampleRate: 16_000)
    private let bytesPerFrame: UInt32 = 4
    private static let bufferDurationSeconds: Double = 0.02
    private static let bufferCount = 6
    private var bufferByteSize: UInt32 {
        UInt32(sampleRate * Double(bytesPerFrame) * Self.bufferDurationSeconds)
    }

    private var frameSampleCount: Int {
        Int(sampleRate * Self.bufferDurationSeconds)
    }

    private var preRollSampleCount: Int {
        Int(sampleRate * Self.preRollDuration)
    }

    private var keptPreRollSampleCount: Int {
        Int(sampleRate * Self.keptPreRollDuration)
    }

    init(status: RecordingStatus) {
        self.status = status
    }

    deinit {
        if let preparedQueue {
            AudioQueueDispose(preparedQueue.queue, true)
        }
        if let warmQueue {
            AudioQueueStop(warmQueue.queue, true)
            AudioQueueDispose(warmQueue.queue, true)
        }
        if let queue {
            AudioQueueDispose(queue, true)
        }
    }

    func prewarmIfAuthorized(inputDeviceUID: String?, warmDuration: TimeInterval = 0) {
        guard !isRecording, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else {
            return
        }

        do {
            _ = try recordingsDirectory()
        } catch {
            NSLog("[Lora Voice] Recording directory prewarm failed: \(error.localizedDescription)")
        }

        // Warmth is only ever created by finishing a recording (`stop(keepWarmFor:)`).
        // App launch / wake / settings changes may refresh an already-warm mic for the
        // same device, but must never start capturing on their own.
        if warmDuration > 0, let warmQueue, warmQueue.inputDeviceUID == inputDeviceUID {
            scheduleWarmExpiry(after: warmDuration)
            return
        }

        disposeWarmQueue()

        // Bluetooth inputs can wake or switch into hands-free mode lazily. Reusing a queue
        // opened while the device was asleep can start successfully but never produce usable
        // mic signal, so always build Bluetooth capture queues fresh on record.
        guard !MicrophoneStore.shared.isBluetoothInputDevice(uid: inputDeviceUID) else {
            disposePreparedQueue()
            return
        }

        // Allocate/configure the queue off the main thread; `AudioQueueStart` is still called
        // on the hotkey path, so the microphone is not kept capturing between recordings.
        prepareQueueAsync(inputDeviceUID: inputDeviceUID)
    }

    /// Starts capture synchronously when microphone permission is already granted.
    /// Returns `false` only for the first-run permission prompt path, where the caller must
    /// fall back to the async `start` method. This keeps normal hotkey starts on the current
    /// call stack so the mic begins listening before any UI, sound, or volume work can delay it.
    @discardableResult
    func startIfAuthorized(inputDeviceUID: String?, startedAt: UInt64 = DispatchTime.now().uptimeNanoseconds) throws -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            let fileURL = try recordingsDirectory()
                .appendingPathComponent("recording-\(Self.timestamp()).wav")
            try startCapture(
                inputDeviceUID: inputDeviceUID,
                fileURL: fileURL,
                isBluetoothInput: MicrophoneStore.shared.isBluetoothInputDevice(uid: inputDeviceUID),
                autoGainEnabled: AppSettings.shared.autoGainEnabled,
                startedAt: startedAt
            )
            return true
        case .notDetermined:
            return false
        case .denied, .restricted:
            throw LoraVoiceError.microphonePermissionDenied
        @unknown default:
            throw LoraVoiceError.microphonePermissionDenied
        }
    }

    /// Starts a cold/prepared capture on `queueLifecycleQueue` when microphone permission is
    /// already granted, allowing the caller to show the recording indicator on the main thread
    /// concurrently with `AudioQueueNewInput` / `AudioQueueStart` (which blocks ~50–80 ms on
    /// Bluetooth mics). Returns `false` if permission is `.notDetermined`.
    func startAuthorizedOffMainThread(
        inputDeviceUID: String?,
        startedAt: UInt64,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            let isBluetoothInput = MicrophoneStore.shared.isBluetoothInputDevice(uid: inputDeviceUID)
            let autoGainEnabled = AppSettings.shared.autoGainEnabled
            let fileURL: URL
            do {
                fileURL = try recordingsDirectory()
                    .appendingPathComponent("recording-\(Self.timestamp()).wav")
            } catch {
                Task { @MainActor in completion(.failure(error)) }
                return true
            }
            queueLifecycleQueue.async { [weak self] in
                guard let self else { return }
                do {
                    try self.startCapture(
                        inputDeviceUID: inputDeviceUID,
                        fileURL: fileURL,
                        isBluetoothInput: isBluetoothInput,
                        autoGainEnabled: autoGainEnabled,
                        startedAt: startedAt
                    )
                    Task { @MainActor in completion(.success(())) }
                } catch {
                    Task { @MainActor in completion(.failure(error)) }
                }
            }
            return true
        case .notDetermined:
            return false
        case .denied, .restricted:
            Task { @MainActor in completion(.failure(LoraVoiceError.microphonePermissionDenied)) }
            return true
        @unknown default:
            Task { @MainActor in completion(.failure(LoraVoiceError.microphonePermissionDenied)) }
            return true
        }
    }

    func start(inputDeviceUID: String?, startedAt: UInt64 = DispatchTime.now().uptimeNanoseconds) async throws {
        guard !isRecording else {
            return
        }

        try await requestMicrophoneAccessIfNeeded()
        let fileURL = try recordingsDirectory()
            .appendingPathComponent("recording-\(Self.timestamp()).wav")
        try startCapture(
            inputDeviceUID: inputDeviceUID,
            fileURL: fileURL,
            isBluetoothInput: MicrophoneStore.shared.isBluetoothInputDevice(uid: inputDeviceUID),
            autoGainEnabled: AppSettings.shared.autoGainEnabled,
            startedAt: startedAt
        )
    }

    private func startCapture(
        inputDeviceUID: String?,
        fileURL: URL,
        isBluetoothInput: Bool,
        autoGainEnabled: Bool,
        startedAt: UInt64
    ) throws {
        guard !isRecording else {
            return
        }

        if isBluetoothInput { disposePreparedQueue() }
        let warmQueue = consumeWarmQueue(inputDeviceUID: inputDeviceUID)
        let preparedQueue = warmQueue == nil && !isBluetoothInput ? consumePreparedQueue(inputDeviceUID: inputDeviceUID) : nil
        lastStartPath = warmQueue != nil ? "warm" : (preparedQueue != nil ? "prepared" : "cold")
        var queue = try warmQueue ?? preparedQueue ?? makeQueue(inputDeviceUID: inputDeviceUID)
        let queueAlreadyRunning = warmQueue != nil

        // Snapshot the setting and reset conditioner state for this recording. The older part of
        // the warm pre-roll calibrates the room noise floor and primes the 80 Hz HPF; only the
        // newest 300 ms is prepended to the recording, processed frame-by-frame so there is no
        // discontinuity into the first live chunk.
        self.autoGainEnabled = autoGainEnabled
        audioConditioner.reset()

        audioLock.lock()
        let rawPreRoll = queueAlreadyRunning ? warmPreRoll.values : []
        warmPreRoll.reset()
        var preRoll: [Float]
        if !rawPreRoll.isEmpty {
            let keptCount = min(rawPreRoll.count, keptPreRollSampleCount)
            let calibrationCount = rawPreRoll.count - keptCount
            if autoGainEnabled, calibrationCount > 0 {
                rawPreRoll.withUnsafeBufferPointer { allSamples in
                    guard let base = allSamples.baseAddress else { return }
                    audioConditioner.primeAndCalibrateNoiseFloor(
                        UnsafeBufferPointer(start: base, count: calibrationCount),
                        frameSize: frameSampleCount
                    )
                }
            }
            preRoll = Array(rawPreRoll[calibrationCount...])
            if autoGainEnabled, !preRoll.isEmpty {
                preRoll.withUnsafeMutableBufferPointer { samples in
                    guard let baseAddress = samples.baseAddress else { return }
                    audioConditioner.processFrames(baseAddress, count: samples.count, frameSize: frameSampleCount)
                }
            }
        } else {
            preRoll = []
        }
        let preRollHasSignal = preRoll.contains { abs($0) >= Self.nonZeroSampleThreshold }
        audioData = preRoll.withUnsafeBytes { Data($0) }
        pendingLiveSamples = preRoll
        isBufferingPendingLiveSamples = true
        capturedBufferCount = 0
        capturedPeak = 0
        capturedMaxRMS = 0
        captureRequestUptime = startedAt
        hasReceivedNonZeroAudio = preRollHasSignal
        firstAudioUptime = preRollHasSignal ? startedAt : nil
        leadingZeroSampleCount = 0
        rawHasDetectedSpeech = false
        rawTrailingSilenceSamples = 0
        currentFileURL = fileURL
        self.queue = queue
        activeInputDeviceUID = inputDeviceUID
        isRecording = true
        isCaptureSealed = false
        promotingWarmQueue = nil
        monitoringBluetoothInput = isBluetoothInput
        captureSession += 1
        let session = captureSession
        captureRebuildAttempts = 0
        audioLock.unlock()

        resetAudioLevel()

        if !queueAlreadyRunning {
            let startStatus = AudioQueueStart(queue, nil)
            if startStatus != noErr {
                AudioQueueDispose(queue, true)
                audioLock.lock()
                self.queue = nil
                audioLock.unlock()

                guard preparedQueue != nil else {
                    audioLock.lock()
                    isRecording = false
                    currentFileURL = nil
                    activeInputDeviceUID = nil
                    promotingWarmQueue = nil
                    audioLock.unlock()
                    throw LoraVoiceError.audioQueueStartFailed(startStatus)
                }

                do {
                    queue = try makeQueue(inputDeviceUID: inputDeviceUID)
                } catch {
                    audioLock.lock()
                    isRecording = false
                    currentFileURL = nil
                    activeInputDeviceUID = nil
                    promotingWarmQueue = nil
                    audioLock.unlock()
                    throw error
                }
                audioLock.lock()
                self.queue = queue
                audioLock.unlock()

                let retryStatus = AudioQueueStart(queue, nil)
                guard retryStatus == noErr else {
                    audioLock.lock()
                    isRecording = false
                    self.queue = nil
                    currentFileURL = nil
                    activeInputDeviceUID = nil
                    promotingWarmQueue = nil
                    audioLock.unlock()
                    AudioQueueDispose(queue, true)
                    throw LoraVoiceError.audioQueueStartFailed(retryStatus)
                }
            }
        }

        scheduleCaptureWatchdog(session: session, inputDeviceUID: inputDeviceUID)
    }

    /// Starts ordered live delivery with any warm pre-roll and startup samples first. Installing
    /// the handler while holding the audio lock prevents a newer mic callback from overtaking them.
    func beginLiveSampleDelivery(_ handler: @escaping ([Float]) -> Void) {
        audioLock.lock()
        if !pendingLiveSamples.isEmpty {
            handler(pendingLiveSamples)
            pendingLiveSamples.removeAll(keepingCapacity: true)
        }
        isBufferingPendingLiveSamples = false
        onLiveSamples = handler
        audioLock.unlock()
    }

    func endLiveSampleDelivery() {
        audioLock.lock()
        onLiveSamples = nil
        pendingLiveSamples.removeAll(keepingCapacity: true)
        isBufferingPendingLiveSamples = false
        audioLock.unlock()
    }

    /// A prewarmed queue can be bound to an input device that has since changed, slept, or
    /// disconnected; `AudioQueueStart` then succeeds but no buffers ever arrive, so the
    /// recording is silent and the waveform never moves. Bluetooth inputs can also deliver
    /// all-zero buffers for ~350–700 ms while HFP/SCO negotiates. If buffers are already
    /// flowing on Bluetooth at 500 ms, wait a grace period (1.3 s total) before rebuilding so
    /// we never tear down the queue mid-SCO-wake.
    private func scheduleCaptureWatchdog(session: Int, inputDeviceUID: String?, isBluetoothWakeGraceCheck: Bool = false) {
        let delay: TimeInterval
        if isBluetoothWakeGraceCheck {
            delay = 0.8
        } else {
            delay = monitoringBluetoothInput ? 0.5 : 0.4
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.verifyCaptureStarted(
                session: session,
                inputDeviceUID: inputDeviceUID,
                isBluetoothWakeGraceCheck: isBluetoothWakeGraceCheck
            )
        }
    }

    private func verifyCaptureStarted(session: Int, inputDeviceUID: String?, isBluetoothWakeGraceCheck: Bool) {
        audioLock.lock()
        let active = isRecording && session == captureSession
        let gotBuffers = capturedBufferCount > 0
        let peak = capturedPeak
        let maxRMS = capturedMaxRMS
        let hasRealAudio = hasReceivedNonZeroAudio
        audioLock.unlock()

        guard active else {
            return
        }

        let gotInput = gotBuffers && (!monitoringBluetoothInput || (hasRealAudio && peak >= Self.usableSignalPeak))
        guard !gotInput else {
            if monitoringBluetoothInput {
                NSLog("[Lora Voice] Bluetooth mic input ready (buffers=\(gotBuffers), peak=\(peak), rms=\(maxRMS))")
            } else if peak < Self.usableSignalPeak {
                // Buffers are flowing but carry (near-)silence. A dying/muted mic looks exactly
                // like this — capture "works", every provider transcribes nothing, and no error
                // fires anywhere. Log it (no rebuild: the user may genuinely just not have spoken
                // yet) so the failure mode shows in the log instead of being a mystery.
                NSLog("[Lora Voice] Mic '\(inputDeviceUID ?? "system default")' is delivering buffers but no signal (peak=\(peak)) — dead or muted microphone?")
            }
            return
        }

        // Bluetooth SCO commonly takes 350–700 ms to deliver the first non-zero frame even when
        // CoreAudio callbacks are already running. Give it a single grace window instead of
        // interrupting negotiation at 500 ms.
        if monitoringBluetoothInput, gotBuffers, !isBluetoothWakeGraceCheck {
            NSLog("[Lora Voice] Bluetooth mic negotiating SCO at 500ms (buffers=\(gotBuffers), peak=\(peak)) — waiting before rebuild")
            scheduleCaptureWatchdog(session: session, inputDeviceUID: inputDeviceUID, isBluetoothWakeGraceCheck: true)
            return
        }

        let maxAttempts = monitoringBluetoothInput ? 1 : maxCaptureRebuildAttempts
        guard captureRebuildAttempts < maxAttempts else {
            NSLog("[Lora Voice] Still no mic input after \(maxAttempts) rebuild(s) — giving up (buffers=\(gotBuffers), peak=\(peak), rms=\(maxRMS))")
            return
        }
        captureRebuildAttempts += 1
        NSLog("[Lora Voice] No mic input after startup delay (attempt \(captureRebuildAttempts), buffers=\(gotBuffers), peak=\(peak), rms=\(maxRMS)) — rebuilding capture queue")

        audioLock.lock()
        let oldQueue = self.queue
        self.queue = nil
        audioLock.unlock()
        if let oldQueue {
            AudioQueueStop(oldQueue, true)
            AudioQueueDispose(oldQueue, true)
        }
        // Drop any stale prewarmed queue so we don't reuse a dead one.
        disposePreparedQueue()

        do {
            let fresh = try makeQueue(inputDeviceUID: inputDeviceUID)
            audioLock.lock()
            self.queue = fresh
            audioLock.unlock()
            let status = AudioQueueStart(fresh, nil)
            if status != noErr {
                AudioQueueDispose(fresh, true)
                audioLock.lock()
                self.queue = nil
                audioLock.unlock()
                NSLog("[Lora Voice] Capture queue rebuild start failed: \(status)")
            }
        } catch {
            NSLog("[Lora Voice] Capture queue rebuild failed: \(error.localizedDescription)")
        }

        // Bluetooth gets a single rebuild attempt — no buffers usually means a wake/profile
        // transition, not a real failure. Non-Bluetooth devices keep retrying because no
        // buffers there usually means a genuine capture setup failure.
        if !monitoringBluetoothInput {
            scheduleCaptureWatchdog(session: session, inputDeviceUID: inputDeviceUID)
        }
    }

    /// Duration of continuous non-speech audio at the end of the active recording, or `nil`
    /// when no speech has been detected yet. Works whether Auto Gain is enabled or not.
    var trailingSilenceMilliseconds: Double? {
        audioLock.lock()
        defer { audioLock.unlock() }
        if autoGainEnabled {
            guard audioConditioner.hasDetectedSpeech else { return nil }
            return audioConditioner.trailingSilenceMilliseconds
        }
        guard rawHasDetectedSpeech else { return nil }
        return sampleRate > 0 ? (Double(rawTrailingSilenceSamples) / sampleRate) * 1000.0 : nil
    }

    /// Stops accepting captured frames and synchronizes with any callback already forwarding its
    /// samples. The audio queue itself remains open until `stop`, allowing a provider flush to begin
    /// before the slower local queue teardown without losing the last frame.
    func sealCaptureForLiveTranscription() {
        audioLock.lock()
        guard isRecording else {
            audioLock.unlock()
            return
        }
        isRecording = false
        onLiveSamples = nil
        pendingLiveSamples.removeAll(keepingCapacity: true)
        isBufferingPendingLiveSamples = false
        isCaptureSealed = true
        audioLock.unlock()
    }

    func stop(keepWarmFor warmDuration: TimeInterval = 0) throws -> RecordedAudio {
        guard (isRecording || isCaptureSealed), let currentFileURL else {
            throw LoraVoiceError.notRecording
        }

        sealCaptureForLiveTranscription()

        let stoppedDeviceUID = activeInputDeviceUID
        var queueToTeardown: AudioQueueRef?
        var shouldScheduleWarmExpiry = false

        audioLock.lock()
        let activeQueue = self.queue
        self.queue = nil
        isCaptureSealed = false
        if let activeQueue {
            if warmDuration > 0 {
                warmPreRoll.reset()
                warmQueue = WarmQueue(queue: activeQueue, inputDeviceUID: stoppedDeviceUID)
                shouldScheduleWarmExpiry = true
            } else {
                queueToTeardown = activeQueue
            }
        }
        let data = audioData
        let maxRMS = capturedMaxRMS
        let peak = capturedPeak
        let bufferCount = capturedBufferCount
        let firstAudioMs: Double? = {
            guard let firstAudioUptime, captureRequestUptime > 0 else { return nil }
            guard firstAudioUptime >= captureRequestUptime else { return 0 }
            return (Double(firstAudioUptime - captureRequestUptime) / 1_000_000 * 10).rounded() / 10
        }()
        let leadingZeroMs = (Double(leadingZeroSampleCount) / sampleRate * 1000 * 10).rounded() / 10
        let rebuildCount = captureRebuildAttempts
        let wasBluetooth = monitoringBluetoothInput
        audioData = Data()
        capturedBufferCount = 0
        capturedPeak = 0
        capturedMaxRMS = 0
        captureRequestUptime = 0
        firstAudioUptime = nil
        hasReceivedNonZeroAudio = false
        leadingZeroSampleCount = 0
        rawHasDetectedSpeech = false
        rawTrailingSilenceSamples = 0
        audioLock.unlock()

        lastCaptureDiagnostics = CaptureDiagnostics(
            isBluetooth: wasBluetooth,
            firstAudioMs: firstAudioMs,
            leadingZeroMs: leadingZeroMs,
            watchdogRebuilds: rebuildCount
        )

        if shouldScheduleWarmExpiry {
            scheduleWarmExpiry(after: warmDuration)
        } else if let queueToTeardown {
            teardownQueueAsync(queueToTeardown, stopFirst: true)
        }

        // Per-recording capture summary, so a dying/muted mic is diagnosable from the log: it
        // delivers buffers of near-silence, which "works" all the way through (no errors — the
        // providers just transcribe nothing). `signal=NONE` here is the tell.
        let deviceName = MicrophoneStore.shared.cachedDeviceName(forUID: stoppedDeviceUID)
        let captureSeconds = Double(data.count / MemoryLayout<Float>.size) / sampleRate
        let signal = maxRMS >= Self.usableSignalRMS ? "ok" : "NONE"
        NSLog("[Lora Voice] Mic capture summary: '%@' %.2fs buffers=%d peak=%.4f maxRMS=%.4f bt=%@ firstAudio=%@ms leadingZero=%.0fms rebuilds=%d signal=%@",
              deviceName, captureSeconds, bufferCount, peak, maxRMS,
              wasBluetooth ? "yes" : "no",
              firstAudioMs.map { String(format: "%.0f", $0) } ?? "nil",
              leadingZeroMs, rebuildCount, signal)

        self.currentFileURL = nil
        activeInputDeviceUID = nil
        resetAudioLevel()

        guard !data.isEmpty, (!monitoringBluetoothInput || maxRMS >= Self.usableSignalRMS) else {
            throw LoraVoiceError.noAudioCaptured
        }

        let sampleRate = self.sampleRate
        let fileURL = currentFileURL

        // Persist the WAV and prune old recordings in the background, purely for history and
        // playback. Consumers that truly need the file (the whisper CLI fallback) await this.
        let persistTask = Task.detached(priority: .utility) {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try WAVEncoder.encode(pcmFloat32: data, sampleRate: sampleRate).write(to: fileURL)
            try? FileLocations.pruneRecordings(keeping: TranscriptHistoryRetention.recordingLimit)
        }

        // Keep raw PCM bytes without eagerly copying into `[Float]` on the main actor; live
        // streaming never needs `samples`, and batch fallbacks materialize them on demand.
        return RecordedAudio(pcmFloat32Data: data, sampleRate: sampleRate, fileURL: fileURL, persistTask: persistTask)
    }

    func cancel() {
        guard isRecording || isCaptureSealed else {
            return
        }

        audioLock.lock()
        isRecording = false
        onLiveSamples = nil
        pendingLiveSamples.removeAll(keepingCapacity: true)
        isBufferingPendingLiveSamples = false
        isCaptureSealed = false
        audioData = Data()
        let queueToTeardown = self.queue
        self.queue = nil
        audioLock.unlock()

        if let queueToTeardown {
            teardownQueueAsync(queueToTeardown, stopFirst: true)
        }

        currentFileURL = nil
        activeInputDeviceUID = nil
        resetAudioLevel()
    }

    func invalidatePrewarm() {
        disposePreparedQueue()
        disposeWarmQueue()
    }

    static func audioDuration(for fileURL: URL) throws -> TimeInterval {
        let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let fileSize = attributes[.size] as? UInt64 ?? 0
        let dataSize = fileSize > 44 ? fileSize - 44 : 0
        return Double(dataSize) / (16_000 * 4)
    }

    fileprivate func handleInputBuffer(_ buffer: AudioQueueBufferRef, queue: AudioQueueRef) {
        let byteCount = Int(buffer.pointee.mAudioDataByteSize)
        guard byteCount > 0 else {
            return
        }

        audioLock.lock()
        guard isRecording else {
            if warmQueue?.queue == queue || promotingWarmQueue == queue {
                let sampleCount = byteCount / MemoryLayout<Float>.size
                let samples = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)
                warmPreRoll.append(
                    UnsafeBufferPointer(start: samples, count: sampleCount),
                    maximumCount: preRollSampleCount
                )
                audioLock.unlock()
                AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            } else if isCaptureSealed && self.queue == queue {
                // Keep the queue supplied during the provider drain, before it becomes warm.
                audioLock.unlock()
                AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            } else {
                audioLock.unlock()
            }
            return
        }

        // Condition in place BEFORE anything consumes the chunk, so the recording buffer,
        // live transcription, the level meter, and the persisted WAV all agree.
        let sampleCount = byteCount / MemoryLayout<Float>.size
        let samples = buffer.pointee.mAudioData.assumingMemoryBound(to: Float.self)

        // While a cold Bluetooth mic is still negotiating HFP/SCO (~350–650 ms), CoreAudio
        // delivers all-zero buffers. Skip appending/streaming those dead zero frames so we
        // don't upload half a second of digital silence or bloat the WAV, while still
        // counting buffers so the watchdog knows CoreAudio is alive.
        if !hasReceivedNonZeroAudio {
            var rawPeak: Float = 0
            for index in 0..<sampleCount {
                rawPeak = max(rawPeak, abs(samples[index]))
            }
            if rawPeak < Self.nonZeroSampleThreshold {
                capturedBufferCount += 1
                if monitoringBluetoothInput {
                    leadingZeroSampleCount += sampleCount
                    audioLock.unlock()
                    AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
                    return
                }
            } else {
                hasReceivedNonZeroAudio = true
                firstAudioUptime = DispatchTime.now().uptimeNanoseconds
            }
        }

        if autoGainEnabled {
            audioConditioner.processChunk(samples, count: sampleCount)
        }
        var peak: Float = 0
        var sum: Float = 0
        for index in 0..<sampleCount {
            let sample = samples[index]
            peak = max(peak, abs(sample))
            sum += sample * sample
        }
        let rms = sampleCount > 0 ? (sum / Float(sampleCount)).squareRoot() : 0

        if !autoGainEnabled {
            if rms >= Self.rawSpeechRMSThreshold {
                rawHasDetectedSpeech = true
                rawTrailingSilenceSamples = 0
            } else if rawHasDetectedSpeech {
                rawTrailingSilenceSamples += sampleCount
            }
        }

        let bytes = buffer.pointee.mAudioData.assumingMemoryBound(to: UInt8.self)
        audioData.append(bytes, count: byteCount)
        capturedBufferCount += 1
        capturedPeak = max(capturedPeak, peak)
        capturedMaxRMS = max(capturedMaxRMS, rms)
        if let onLiveSamples {
            onLiveSamples(Array(UnsafeBufferPointer(start: samples, count: sampleCount)))
        } else if isBufferingPendingLiveSamples {
            pendingLiveSamples.append(contentsOf: UnsafeBufferPointer(start: samples, count: sampleCount))
        }
        let level = WaveformLevel.amplitude(rms: rms, conditioner: autoGainEnabled ? audioConditioner : nil)
        audioLock.unlock()

        updateAudioLevel(level)
        AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
    }

    private func updateAudioLevel(_ level: Double) {
        let now = DispatchTime.now().uptimeNanoseconds
        guard now &- lastLevelUpdateUptime >= Self.minLevelUpdateIntervalNanos else {
            return
        }
        lastLevelUpdateUptime = now

        DispatchQueue.main.async { [weak self] in
            self?.status.updateAudioLevel(level)
        }
    }

    private func resetAudioLevel() {
        lastLevelUpdateUptime = 0
        DispatchQueue.main.async { [weak self] in
            self?.status.updateAudioLevel(0)
        }
    }

    private func setInputDevice(uid: String, queue: AudioQueueRef) throws {
        var deviceUID = uid as CFString
        let status = withUnsafeMutablePointer(to: &deviceUID) { pointer in
            AudioQueueSetProperty(queue, kAudioQueueProperty_CurrentDevice, pointer, UInt32(MemoryLayout<CFString>.size))
        }

        guard status == noErr else {
            throw LoraVoiceError.audioDeviceSelectionFailed(status)
        }
    }

    private func prepareQueueAsync(inputDeviceUID: String?) {
        audioLock.lock()
        if let preparedQueue, preparedQueue.inputDeviceUID == inputDeviceUID {
            audioLock.unlock()
            return
        }
        let existing = preparedQueue
        preparedQueue = nil
        prepareGeneration += 1
        let generation = prepareGeneration
        audioLock.unlock()

        queueLifecycleQueue.async { [weak self] in
            if let existing {
                AudioQueueDispose(existing.queue, true)
            }
            guard let self else { return }
            do {
                let queue = try self.makeQueue(inputDeviceUID: inputDeviceUID)
                self.audioLock.lock()
                let keep = !self.isRecording && self.prepareGeneration == generation && self.preparedQueue == nil
                if keep {
                    self.preparedQueue = PreparedQueue(queue: queue, inputDeviceUID: inputDeviceUID)
                }
                self.audioLock.unlock()
                if !keep {
                    AudioQueueDispose(queue, true)
                }
            } catch {
                NSLog("[Lora Voice] Microphone prewarm failed: \(error.localizedDescription)")
            }
        }
    }

    private func consumeWarmQueue(inputDeviceUID: String?) -> AudioQueueRef? {
        audioLock.lock()
        guard let warmQueue else {
            audioLock.unlock()
            return nil
        }

        guard warmQueue.inputDeviceUID == inputDeviceUID else {
            audioLock.unlock()
            disposeWarmQueue()
            return nil
        }

        self.warmQueue = nil
        promotingWarmQueue = warmQueue.queue
        audioLock.unlock()
        cancelWarmExpiry()
        return warmQueue.queue
    }

    private func consumePreparedQueue(inputDeviceUID: String?) -> AudioQueueRef? {
        audioLock.lock()
        prepareGeneration += 1
        guard let preparedQueue else {
            audioLock.unlock()
            return nil
        }

        self.preparedQueue = nil
        audioLock.unlock()

        guard preparedQueue.inputDeviceUID == inputDeviceUID else {
            teardownQueueAsync(preparedQueue.queue, stopFirst: false)
            return nil
        }

        return preparedQueue.queue
    }

    private func makeQueue(inputDeviceUID: String?) throws -> AudioQueueRef {
        var format = audioFormat()
        var queue: AudioQueueRef?
        let queueStatus = AudioQueueNewInput(&format, audioQueueInputCallback, Unmanaged.passUnretained(self).toOpaque(), nil, nil, 0, &queue)
        guard queueStatus == noErr, let queue else {
            throw LoraVoiceError.audioQueueSetupFailed(queueStatus)
        }

        do {
            if let inputDeviceUID {
                try setInputDevice(uid: inputDeviceUID, queue: queue)
            }
            try enqueueBuffers(on: queue)
            return queue
        } catch {
            AudioQueueDispose(queue, true)
            throw error
        }
    }

    private func enqueueBuffers(on queue: AudioQueueRef) throws {
        // Short buffers (~20 ms) so live streaming delivers audio sooner and stop-time
        // buffer quantization lag drops from ~50 ms to ~20 ms, with 6 buffers (120 ms) of
        // ring headroom against callback jitter.
        for _ in 0..<Self.bufferCount {
            var buffer: AudioQueueBufferRef?
            let allocateStatus = AudioQueueAllocateBuffer(queue, bufferByteSize, &buffer)
            guard allocateStatus == noErr, let buffer else {
                throw LoraVoiceError.audioQueueSetupFailed(allocateStatus)
            }

            let enqueueStatus = AudioQueueEnqueueBuffer(queue, buffer, 0, nil)
            guard enqueueStatus == noErr else {
                throw LoraVoiceError.audioQueueSetupFailed(enqueueStatus)
            }
        }
    }

    private func disposePreparedQueue() {
        audioLock.lock()
        prepareGeneration += 1
        let existing = preparedQueue
        preparedQueue = nil
        audioLock.unlock()

        if let existing {
            teardownQueueAsync(existing.queue, stopFirst: false)
        }
    }

    private func scheduleWarmExpiry(after duration: TimeInterval) {
        cancelWarmExpiry()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, !self.isRecording else { return }
            self.disposeWarmQueue()
        }
        warmExpiryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: workItem)
    }

    private func cancelWarmExpiry() {
        warmExpiryWorkItem?.cancel()
        warmExpiryWorkItem = nil
    }

    private func disposeWarmQueue() {
        cancelWarmExpiry()
        audioLock.lock()
        let existing = warmQueue
        warmQueue = nil
        warmPreRoll.reset()
        audioLock.unlock()

        if let existing {
            teardownQueueAsync(existing.queue, stopFirst: true)
        }
    }

    private func teardownQueueAsync(_ queue: AudioQueueRef, stopFirst: Bool) {
        queueLifecycleQueue.async {
            if stopFirst {
                AudioQueueStop(queue, true)
            }
            AudioQueueDispose(queue, true)
        }
    }

    private func recordingsDirectory() throws -> URL {
        if let cachedRecordingsDirectory {
            return cachedRecordingsDirectory
        }

        let directory = try FileLocations.recordingsDirectory()
        cachedRecordingsDirectory = directory
        return directory
    }

    func requestMicrophoneAccessIfNeeded() async throws {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:
            return
        case .notDetermined:
            let granted = await AVCaptureDevice.requestAccess(for: .audio)
            guard granted else {
                throw LoraVoiceError.microphonePermissionDenied
            }
        case .denied, .restricted:
            throw LoraVoiceError.microphonePermissionDenied
        @unknown default:
            throw LoraVoiceError.microphonePermissionDenied
        }
    }

    private func audioFormat() -> AudioStreamBasicDescription {
        AudioStreamBasicDescription(
            mSampleRate: sampleRate,
            mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: bytesPerFrame,
            mFramesPerPacket: 1,
            mBytesPerFrame: bytesPerFrame,
            mChannelsPerFrame: 1,
            mBitsPerChannel: 32,
            mReserved: 0
        )
    }

    private static let timestampFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withDashSeparatorInDate, .withColonSeparatorInTime]
        return formatter
    }()

    private static func timestamp() -> String {
        timestampFormatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
    }
}

private func audioQueueInputCallback(
    userData: UnsafeMutableRawPointer?,
    queue: AudioQueueRef,
    buffer: AudioQueueBufferRef,
    startTime: UnsafePointer<AudioTimeStamp>,
    packetCount: UInt32,
    packetDescriptions: UnsafePointer<AudioStreamPacketDescription>?
) {
    guard let userData else {
        return
    }

    let recorder = Unmanaged<AudioRecorder>.fromOpaque(userData).takeUnretainedValue()
    recorder.handleInputBuffer(buffer, queue: queue)
}

extension Data {
    mutating func appendString(_ string: String) {
        append(string.data(using: .utf8)!)
    }

    mutating func appendUInt16LE(_ value: UInt16) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }

    mutating func appendUInt32LE(_ value: UInt32) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
