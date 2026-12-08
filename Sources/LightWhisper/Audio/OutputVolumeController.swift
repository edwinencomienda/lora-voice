import LightWhisperCore
import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import SwiftUI

@MainActor
final class OutputVolumeController: ObservableObject {
    /// The live system output volume (0–100) while ducking is active, for display in Settings.
    @Published private(set) var liveOutputVolume: Int?
    /// True from the moment we begin ducking for a recording until the volume is restored.
    @Published private(set) var isActive = false

    private let settings: AppSettings
    private let lastKnownVolumeKey = "lastKnownOutputVolume"
    private let restoreVerificationDelayNanos: UInt64 = 200_000_000
    private let duckVerificationDelayNanos: UInt64 = 500_000_000
    private let volumeTolerance = 2

    private var originalOutputVolume: Int?
    private var mutedToVolume: Int?
    private var operationId = 0
    private var selfHealTask: Task<Void, Never>?
    private var duckVerificationTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var volumeOpTask: Task<Void, Never>?
    private var capturedVolumeTask: Task<Int?, Never>?

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Public

    /// Call at recording start. Reads the current output volume now — concurrently with the start
    /// cue playing — so committing the duck later is usually a single fast write. Also starts
    /// verification so rapid recordings still get ducked if the cue callback is delayed.
    func prepareDuck() {
        guard settings.systemAudioWhileRecording != .off else { return }

        // Supersede any in-flight restore from a just-finished recording. Without this, a
        // restore whose fade-up completes in the gap between prepareDuck and commitDuck would
        // run finishRestore — flipping isActive back to false and clearing the baseline — so
        // commitDuck's `guard isActive` would fail and the volume would never get lowered.
        // Bumping the operation id makes that restore stale, so it bails instead of tearing
        // down the session we're starting here.
        _ = beginOperation()

        isActive = true
        startPolling()

        // Only read the system volume when starting from a settled, un-ducked state. If a
        // previous duck/restore is still in flight, originalOutputVolume already holds the
        // true baseline; re-reading now could capture a mid-fade (raised-but-not-yet-full)
        // value as the "original", making the next duck lower from the wrong level or skip it.
        if originalOutputVolume == nil {
            capturedVolumeTask?.cancel()
            capturedVolumeTask = Task { await self.readOutputVolume() }
        }
        scheduleDuckVerification()
    }

    /// Call the instant the start cue has finished playing. Lowers the system volume to the target.
    func commitDuck() {
        guard isActive, settings.systemAudioWhileRecording != .off else { return }
        enqueueOperation { await self.duck(operationId: $0) }
    }

    func restoreAfterRecording() {
        cancelDuckVerification()
        isActive = false
        // Fade the volume back up gradually when recording finishes. Always supersede any
        // in-flight duck (don't gate on originalOutputVolume): a fast stop can land while
        // duck is still reading the original, and bailing here would let duck lower the
        // volume afterwards with nothing to undo it.
        enqueueOperation { await self.restore(operationId: $0, instant: false) }
    }

    func restoreInstant() {
        cancelDuckVerification()
        isActive = false
        enqueueOperation { await self.restore(operationId: $0, instant: true) }
    }

    /// Run volume operations strictly one at a time. A new operation supersedes the previous
    /// (in-flight fades bail on the bumped operation id) and waits for it to fully unwind
    /// before issuing any `osascript` volume command — so a lower and a raise-fade can never
    /// have commands in flight at once and visibly fight each other.
    private func enqueueOperation(_ body: @escaping (Int) async -> Void) {
        let opId = beginOperation()
        let previous = volumeOpTask
        volumeOpTask = Task { @MainActor in
            await previous?.value
            await body(opId)
        }
    }

    /// Waits for any queued volume operation (e.g. the post-recording restore fade) to
    /// finish. The stop cue plays through the system output, so playing it while the
    /// restore is still mid-fade cuts it off or mutes its start.
    func waitForPendingOperations() async {
        await volumeOpTask?.value
    }

    func recoverIfNeeded() {
        Task { await recover() }
    }

    // MARK: - Core

    private func duck(operationId opId: Int) async {
        // Resolve the original volume from the read kicked off in prepareDuck (usually already
        // done, so this is instant). If the current system volume is already at the app's
        // lowered/muted level, recover the saved last valid volume instead of treating the
        // lowered value as the new original.
        if originalOutputVolume == nil {
            let current: Int?
            if let task = capturedVolumeTask {
                current = await task.value
            } else {
                current = await readOutputVolume()
            }
            guard !isStale(opId) else { return }
            guard let original = originalVolumeCandidate(from: current) else { return }
            originalOutputVolume = original
            saveLastKnownOutputVolume(original)
        }

        guard let original = originalOutputVolume,
              let target = targetVolume(for: original) else {
            originalOutputVolume = nil
            return
        }

        // Lower the system volume in one instant jump, right as the start cue finishes.
        guard await setOutputVolume(target) else { return }
        guard !isStale(opId) else { return }
        mutedToVolume = target
    }

    private func restore(operationId opId: Int, instant: Bool) async {
        guard let target = originalOutputVolume ?? lastKnownOutputVolume else {
            // Nothing was captured and there is no durable fallback — the volume was never
            // touched, so just clear transient state.
            finishRestore(opId: opId, selfHealTarget: nil)
            return
        }

        let restored: Bool
        if mutedToVolume != nil {
            if instant {
                restored = await setOutputVolume(target)
            } else {
                restored = await fade(to: target, operationId: opId)
            }
        } else if let current = await readOutputVolume(), shouldRestore(currentVolume: current, to: target) {
            restored = await setOutputVolume(target)
        } else {
            restored = true
        }

        if isStale(opId) { return }
        finishRestore(opId: opId, selfHealTarget: restored ? target : nil)
    }

    /// Raise the volume back up in two steps: first to 70% of the original level, then to the
    /// full original. Each applied level is recorded in `mutedToVolume` so an interrupting
    /// operation can resume from the partial level. Returns false if superseded mid-fade or if
    /// macOS rejects a volume write.
    @discardableResult
    private func fade(to target: Int, operationId opId: Int) async -> Bool {
        let steps = [Int((Double(target) * 0.7).rounded()), target]
        for (index, level) in steps.enumerated() {
            if isStale(opId) { return false }
            guard await setOutputVolume(level) else { return false }
            mutedToVolume = level
            if isStale(opId) { return false }
            if index < steps.count - 1 {
                try? await Task.sleep(nanoseconds: 30_000_000)
            }
        }
        return true
    }

    private func finishRestore(opId: Int, selfHealTarget target: Int?) {
        originalOutputVolume = nil
        mutedToVolume = nil
        capturedVolumeTask?.cancel()
        capturedVolumeTask = nil
        stopPolling()
        isActive = false
        liveOutputVolume = nil
        if let target {
            scheduleSelfHeal(operationId: opId, target: target)
        }
    }

    private func recover() async {
        guard let saved = lastKnownOutputVolume, saved > 0,
              let current = await readOutputVolume(), shouldRestore(currentVolume: current, to: saved) else {
            return
        }

        try? await Task.sleep(nanoseconds: 500_000_000)
        guard let after = await readOutputVolume(), shouldRestore(currentVolume: after, to: saved) else {
            if let after = await readOutputVolume(), abs(after - saved) <= volumeTolerance {
                clearLastKnownOutputVolume()
            }
            return
        }

        if await setOutputVolume(saved) {
            clearLastKnownOutputVolume()
        }
    }

    private func scheduleDuckVerification() {
        duckVerificationTask?.cancel()
        duckVerificationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: duckVerificationDelayNanos)
            await verifyDuckApplied()
        }
    }

    private func verifyDuckApplied() async {
        guard isActive, settings.systemAudioWhileRecording != .off else { return }

        if let original = originalOutputVolume,
           let target = targetVolume(for: original),
           let current = await readOutputVolume(),
           abs(current - target) <= volumeTolerance {
            scheduleDuckVerification()
            return
        }

        enqueueOperation { await self.duck(operationId: $0) }
        scheduleDuckVerification()
    }

    private func cancelDuckVerification() {
        duckVerificationTask?.cancel()
        duckVerificationTask = nil
    }

    private func scheduleSelfHeal(operationId opId: Int, target: Int) {
        selfHealTask?.cancel()
        selfHealTask = Task {
            try? await Task.sleep(nanoseconds: restoreVerificationDelayNanos)
            guard !isStale(opId) else { return }
            guard let current = await readOutputVolume() else { return }

            if shouldRestore(currentVolume: current, to: target) {
                let fallback = lastKnownOutputVolume ?? target
                guard await setOutputVolume(fallback) else { return }
                guard !isStale(opId) else { return }
                clearLastKnownOutputVolume()
                return
            }

            if abs(current - target) <= volumeTolerance {
                clearLastKnownOutputVolume()
            }
        }
    }

    // MARK: - Helpers

    private func targetVolume(for original: Int) -> Int? {
        switch settings.systemAudioWhileRecording {
        case .mute:
            return 0
        case .lower:
            return Int((Double(original) * Double(settings.systemAudioLowerPercent) / 100.0).rounded())
        case .off:
            return nil
        }
    }

    private func originalVolumeCandidate(from current: Int?) -> Int? {
        guard let current, current > 0 else {
            return lastKnownOutputVolume
        }

        guard let saved = lastKnownOutputVolume,
              saved > current,
              shouldRestore(currentVolume: current, to: saved) else {
            return current
        }

        return saved
    }

    private func shouldRestore(currentVolume current: Int, to saved: Int) -> Bool {
        if current == 0 { return true }
        guard saved > current else { return false }
        guard let lowered = targetVolume(for: saved) else { return false }
        return current <= lowered + volumeTolerance
    }

    private func beginOperation() -> Int {
        operationId += 1
        selfHealTask?.cancel()
        selfHealTask = nil
        return operationId
    }

    private func isStale(_ opId: Int) -> Bool {
        operationId != opId
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task {
            while !Task.isCancelled && isActive {
                if let volume = await readOutputVolume() {
                    liveOutputVolume = volume
                }
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
        }
    }

    private func stopPolling() {
        pollTask?.cancel()
        pollTask = nil
    }

    private func saveLastKnownOutputVolume(_ volume: Int) {
        guard volume > 0 else { return }
        lastKnownOutputVolume = volume
    }

    private func clearLastKnownOutputVolume() {
        lastKnownOutputVolume = nil
    }

    private var lastKnownOutputVolume: Int? {
        get {
            guard PreferencesStore.shared.object(forKey: lastKnownVolumeKey) != nil else { return nil }
            let volume = PreferencesStore.shared.integer(forKey: lastKnownVolumeKey)
            return volume > 0 ? volume : nil
        }
        set {
            if let newValue, newValue > 0 {
                PreferencesStore.shared.set(min(100, max(1, newValue)), forKey: lastKnownVolumeKey)
            } else {
                PreferencesStore.shared.removeObject(forKey: lastKnownVolumeKey)
            }
        }
    }

    private func readOutputVolume() async -> Int? {
        // CoreAudio first (~1ms); osascript only as a fallback for devices that don't
        // expose a settable main volume. The osascript path spawns a process per call
        // (~100–300ms), which used to delay the post-recording restore enough for the
        // stop cue to play mid-fade.
        if let volume = Self.coreAudioOutputVolume() {
            return volume
        }
        guard let output = await runOSAScript("output volume of (get volume settings)") else { return nil }
        return Int(output)
    }

    // MARK: - CoreAudio volume (fast path)

    private static func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceID = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceID)
        return status == noErr && deviceID != kAudioObjectUnknown ? deviceID : nil
    }

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private static func coreAudioOutputVolume() -> Int? {
        guard let deviceID = defaultOutputDeviceID() else { return nil }
        var address = volumeAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        guard status == noErr else { return nil }
        return Int((volume * 100).rounded())
    }

    private static func coreAudioSetOutputVolume(_ volume: Int) -> Bool {
        guard let deviceID = defaultOutputDeviceID() else { return false }
        var address = volumeAddress()
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(deviceID, &address),
              AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
              settable.boolValue
        else { return false }
        var value = Float32(max(0, min(100, volume))) / 100
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        return status == noErr
    }

    @discardableResult
    private func setOutputVolume(_ volume: Int) async -> Bool {
        let clamped = max(0, min(100, volume))
        var success = Self.coreAudioSetOutputVolume(clamped)
        if !success {
            success = await runOSAScript("set volume output volume \(clamped)") != nil
        }
        if success && isActive {
            liveOutputVolume = clamped
        }
        return success
    }

    private func runOSAScript(_ script: String) async -> String? {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                process.arguments = ["-e", script]
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()

                do {
                    try process.run()
                    process.waitUntilExit()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    let output = String(data: data, encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(returning: process.terminationStatus == 0 ? output : nil)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
