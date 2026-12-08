import LightWhisperCore
import AudioToolbox
import CoreAudio
import Foundation

/// Raises the microphone input volume to 100% while recording, then restores the
/// original level when recording stops — the reverse of `OutputVolumeController`'s
/// ducking. Keeps the last original input volume per device in UserDefaults, self-heals
/// if the volume stays boosted after restore, and recovers on launch if the app quit
/// mid-boost.
///
/// Bluetooth mics are left untouched: recording from one already forces it into mono
/// hands-free (HFP) mode, and writing its input gain leaves the device lowered for every
/// other app afterwards.
@MainActor
final class InputVolumeController: ObservableObject {
    private let settings: AppSettings
    private let lastKnownVolumesKey = "lastKnownInputVolumes"
    private let boostVerificationDelayNanos: UInt64 = 500_000_000
    private let restoreVerificationDelayNanos: UInt64 = 200_000_000
    private let volumeTolerance = 2
    private let boostTarget = 100

    /// The device captured at boost time. All reads/writes for the session target this
    /// exact device, so a mid-recording mic switch can never restore the wrong one.
    private var session: (id: AudioDeviceID, uid: String)?
    private var originalInputVolume: Int?
    private var boosted = false
    private var operationId = 0
    private var boostVerificationTask: Task<Void, Never>?
    private var selfHealTask: Task<Void, Never>?

    init(settings: AppSettings) {
        self.settings = settings
    }

    // MARK: - Public

    /// Call at recording start. Captures the current input volume and raises it to 100%.
    func boost() {
        guard settings.micInputBoostEnabled else { return }
        guard let device = resolveRecordingDevice() else { return }
        // Never touch a Bluetooth mic's gain — see the type doc.
        guard !device.isBluetooth else { return }

        let opId = beginOperation()
        let sessionDevice = (id: device.id, uid: device.uid)
        session = sessionDevice

        // Only capture a fresh baseline from a settled state; if a previous boost/restore
        // is still in flight, originalInputVolume already holds the true original.
        if originalInputVolume == nil {
            guard let current = readInputVolume(deviceID: device.id) else { clearSession(); return }
            // If the volume is already at the boosted level, prefer this device's saved
            // original (the app may have quit mid-boost) instead of treating 100% as the
            // baseline. The saved value is keyed by device, so another mic's level never
            // leaks in here.
            let original = (current >= boostTarget - volumeTolerance)
                ? (lastKnownInputVolume(forUID: device.uid) ?? current)
                : current
            originalInputVolume = original
            saveLastKnownInputVolume(original, forUID: device.uid)
        }

        guard let original = originalInputVolume, original < boostTarget else {
            // Already at full volume — nothing to change or undo.
            clearSession()
            return
        }

        boosted = setInputVolume(boostTarget, deviceID: device.id)
        scheduleBoostVerification(operationId: opId, device: sessionDevice)
    }

    /// Call when recording stops (or is canceled). Restores the original input volume.
    func restoreAfterRecording() {
        cancelBoostVerification()
        let opId = beginOperation()

        guard let device = session else { return }
        guard let target = originalInputVolume ?? lastKnownInputVolume(forUID: device.uid) else {
            clearSession()
            return
        }

        if boosted || isBoostedAboveTarget(target, deviceID: device.id) {
            _ = setInputVolume(target, deviceID: device.id)
        }
        clearSession()
        scheduleSelfHeal(operationId: opId, target: target, device: device)
    }

    /// Call once on launch: if the app quit mid-boost, a mic is still at 100% while its
    /// saved original is lower — put each affected device back.
    func recoverIfNeeded() {
        guard let dict = savedVolumes() else { return }
        let devices = (try? AudioInputDeviceManager.inputDevices()) ?? []
        for (uid, saved) in dict {
            guard saved < boostTarget, let device = devices.first(where: { $0.uid == uid }) else { continue }
            let current = readInputVolume(deviceID: device.id) ?? 0
            if isBoosted(current: current, original: saved) {
                if setInputVolume(saved, deviceID: device.id) {
                    clearLastKnownInputVolume(forUID: uid)
                }
            } else {
                clearLastKnownInputVolume(forUID: uid)
            }
        }
    }

    // MARK: - Verification / self-heal

    /// Re-checks shortly after boosting that the volume actually reached 100% (some
    /// devices apply input volume writes lazily) and retries once if not.
    private func scheduleBoostVerification(operationId opId: Int, device: (id: AudioDeviceID, uid: String)) {
        boostVerificationTask?.cancel()
        boostVerificationTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: boostVerificationDelayNanos)
            guard !self.isStale(opId), self.originalInputVolume != nil else { return }
            if let current = self.readInputVolume(deviceID: device.id), current < self.boostTarget - self.volumeTolerance {
                self.boosted = self.setInputVolume(self.boostTarget, deviceID: device.id) || self.boosted
            }
        }
    }

    /// Verifies shortly after restore that the volume actually left the boosted level;
    /// if it's still stuck at 100%, writes the original again.
    private func scheduleSelfHeal(operationId opId: Int, target: Int, device: (id: AudioDeviceID, uid: String)) {
        selfHealTask?.cancel()
        selfHealTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: restoreVerificationDelayNanos)
            guard !self.isStale(opId) else { return }
            guard let current = self.readInputVolume(deviceID: device.id) else { return }

            if self.isBoosted(current: current, original: target) {
                guard self.setInputVolume(target, deviceID: device.id) else { return }
            }
            self.clearLastKnownInputVolume(forUID: device.uid)
        }
    }

    private func cancelBoostVerification() {
        boostVerificationTask?.cancel()
        boostVerificationTask = nil
    }

    private func clearSession() {
        session = nil
        originalInputVolume = nil
        boosted = false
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

    private func isBoostedAboveTarget(_ target: Int, deviceID: AudioDeviceID) -> Bool {
        guard let current = readInputVolume(deviceID: deviceID) else { return false }
        return isBoosted(current: current, original: target)
    }

    private func isBoosted(current: Int, original: Int) -> Bool {
        current >= boostTarget - volumeTolerance && original < boostTarget - volumeTolerance
    }

    // MARK: - Persistence (per device UID)

    private func savedVolumes() -> [String: Int]? {
        PreferencesStore.shared.dictionary(forKey: lastKnownVolumesKey) as? [String: Int]
    }

    private func lastKnownInputVolume(forUID uid: String) -> Int? {
        savedVolumes()?[uid]
    }

    private func saveLastKnownInputVolume(_ volume: Int, forUID uid: String) {
        guard volume < boostTarget else { return }
        var dict = savedVolumes() ?? [:]
        dict[uid] = max(0, volume)
        PreferencesStore.shared.set(dict, forKey: lastKnownVolumesKey)
    }

    private func clearLastKnownInputVolume(forUID uid: String) {
        guard var dict = savedVolumes() else { return }
        dict[uid] = nil
        PreferencesStore.shared.set(dict, forKey: lastKnownVolumesKey)
    }

    // MARK: - CoreAudio input volume

    /// The device the app records from: the user-selected mic if one is set and present,
    /// otherwise the system default input device. Resolved from `MicrophoneStore`'s CoreAudio
    /// cache so recording start doesn't repeat device enumeration IPC.
    private func resolveRecordingDevice() -> (id: AudioDeviceID, uid: String, isBluetooth: Bool)? {
        guard let device = MicrophoneStore.shared.resolvedRecordingDevice() else { return nil }
        return (device.id, device.uid, device.isBluetooth)
    }

    private static func volumeAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeInput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func readInputVolume(deviceID: AudioDeviceID) -> Int? {
        var address = Self.volumeAddress()
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume)
        guard status == noErr else { return nil }
        return Int((volume * 100).rounded())
    }

    @discardableResult
    private func setInputVolume(_ volume: Int, deviceID: AudioDeviceID) -> Bool {
        var address = Self.volumeAddress()
        var settable = DarwinBoolean(false)
        guard AudioObjectHasProperty(deviceID, &address),
              AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr,
              settable.boolValue
        else { return false }
        var value = Float32(max(0, min(100, volume))) / 100
        let status = AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &value)
        return status == noErr
    }
}
