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

/// A microphone the app has seen, remembered by its stable CoreAudio UID. The list of
/// these (in priority order) is what drives device selection — kept even while a device
/// is unplugged so the user can reorder devices that aren't currently connected.
struct KnownMicrophone: Codable, Equatable, Identifiable {
    let uid: String
    var name: String
    var id: String { uid }
}

/// Microphone selection backed by a priority list instead of one fixed device.
///
/// When `useSystemDefault` is off, recording resolves to the first microphone in
/// `priorityList` that is currently connected — so unplugging the top device (e.g. a
/// dock mic) automatically falls back to the next one (e.g. the built-in mic), like
/// Spokenly. With it on, recording always follows the macOS default input.
final class MicrophoneStore {
    static let shared = MicrophoneStore()
    /// Posted whenever the resolved configuration may have changed: the toggle, the
    /// priority order, or the set of connected devices.
    static let selectedDeviceDidChangeNotification = Notification.Name("MicrophoneStoreSelectedDeviceDidChange")

    private let useSystemDefaultKey = "microphoneUseSystemDefault"
    private let priorityListKey = "microphonePriorityList"
    private let legacyDeviceUIDKey = "selectedMicrophoneUID"

    private var deviceListListener: AudioObjectPropertyListenerBlock?
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var cachedSnapshot: AudioInputDeviceManager.DeviceSnapshot?

    init() {
        migrateLegacySelectionIfNeeded()
        syncKnownDevices()
        startObservingDeviceChanges()
    }

    private func currentSnapshot() -> AudioInputDeviceManager.DeviceSnapshot {
        if let cachedSnapshot {
            return cachedSnapshot
        }
        return refreshSnapshot()
    }

    @discardableResult
    private func refreshSnapshot() -> AudioInputDeviceManager.DeviceSnapshot {
        let snapshot = (try? AudioInputDeviceManager.snapshot()) ?? AudioInputDeviceManager.DeviceSnapshot(
            inputDevices: [],
            defaultInputDevice: nil,
            virtualInputDeviceUIDs: []
        )
        cachedSnapshot = snapshot
        return snapshot
    }

    // MARK: - Stored configuration

    /// When true, recording follows the macOS default input device and the priority list
    /// is ignored. Defaults to true (matches the previous "System Default" behavior).
    var useSystemDefault: Bool {
        get {
            guard PreferencesStore.shared.object(forKey: useSystemDefaultKey) != nil else { return true }
            return PreferencesStore.shared.bool(forKey: useSystemDefaultKey)
        }
        set {
            guard newValue != useSystemDefault else { return }
            PreferencesStore.shared.set(newValue, forKey: useSystemDefaultKey)
            postChange()
        }
    }

    /// Known microphones in priority order. Recording uses the first one connected.
    var priorityList: [KnownMicrophone] {
        get {
            guard let data = PreferencesStore.shared.data(forKey: priorityListKey),
                  let list = try? JSONDecoder().decode([KnownMicrophone].self, from: data) else {
                return []
            }
            return list
        }
        set {
            guard newValue != priorityList else { return }
            persist(newValue)
            postChange()
        }
    }

    private func persist(_ list: [KnownMicrophone]) {
        PreferencesStore.shared.set(try? JSONEncoder().encode(list), forKey: priorityListKey)
    }

    // MARK: - Resolution

    /// Resolve saved priority against current devices, including uniquely named devices
    /// whose system UID changed after reconnecting.
    func priorityGroups(connectedDevices: [AudioInputDevice]) -> [MicrophonePriorityGroup] {
        let saved = priorityList.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        let connected = connectedDevices.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        return MicrophonePriorityResolver.groups(priority: saved, connected: connected)
    }

    func resolvedDeviceUID(connectedDevices: [AudioInputDevice]) -> String? {
        guard !useSystemDefault else { return nil }
        let saved = priorityList.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        let connected = connectedDevices.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        return MicrophonePriorityResolver.resolve(priority: saved, connected: connected)
    }

    func resolvedDeviceUID() -> String? {
        guard !useSystemDefault else { return nil }
        return resolvedDeviceUID(connectedDevices: currentSnapshot().inputDevices)
    }

    func resolvedRecordingDevice() -> AudioInputDevice? {
        let snapshot = currentSnapshot()
        if let uid = resolvedDeviceUID(connectedDevices: snapshot.inputDevices),
           let device = snapshot.inputDevices.first(where: { $0.uid == uid }) {
            return device
        }
        return snapshot.defaultInputDevice
    }

    func isBluetoothInputDevice(uid: String?) -> Bool {
        let snapshot = currentSnapshot()
        if let uid {
            return snapshot.inputDevices.first(where: { $0.uid == uid })?.isBluetooth ?? false
        }
        return snapshot.defaultInputDevice?.isBluetooth ?? false
    }

    func cachedDeviceName(forUID uid: String?) -> String {
        let snapshot = currentSnapshot()
        if let uid {
            return snapshot.inputDevices.first(where: { $0.uid == uid })?.name ?? uid
        }
        return snapshot.defaultInputDevice?.name ?? "system default"
    }

    func resolvedDeviceName() -> String {
        let snapshot = currentSnapshot()
        if useSystemDefault {
            return snapshot.defaultInputDevice?.name ?? "System Default"
        }

        guard let uid = resolvedDeviceUID(connectedDevices: snapshot.inputDevices) else {
            return snapshot.defaultInputDevice?.name ?? "System Default"
        }
        return snapshot.inputDevices.first(where: { $0.uid == uid })?.name ?? "Selected Microphone"
    }

    // MARK: - Known-device sync

    /// Adds any newly-seen connected devices to the end of the priority list and refreshes
    /// stored names. Does not remove unplugged devices — they stay in the list so the user
    /// can keep them ordered. Returns the currently-connected devices for convenience.
    @discardableResult
    func syncKnownDevices() -> [AudioInputDevice] {
        let snapshot = refreshSnapshot()
        let connected = snapshot.inputDevices
        var list = priorityList
        var changed = false

        // Drop virtual/aggregate devices (BlackHole, Loom/Teams/Zoom, aggregates) that may
        // have been saved before they were filtered out, but only ones currently present —
        // a genuinely disconnected physical device isn't here and is left alone.
        let virtualUIDs = snapshot.virtualInputDeviceUIDs
        if !virtualUIDs.isEmpty {
            let before = list.count
            list.removeAll { virtualUIDs.contains($0.uid) }
            if list.count != before { changed = true }
        }

        for device in connected {
            if let index = list.firstIndex(where: { $0.uid == device.uid }) {
                if list[index].name != device.name {
                    list[index].name = device.name
                    changed = true
                }
            } else {
                list.append(KnownMicrophone(uid: device.uid, name: device.name))
                changed = true
            }
        }

        if changed {
            // Persist without re-posting; callers that need a notification post their own.
            persist(list)
        }
        return connected
    }

    // MARK: - Convenience mutations

    /// Forget a microphone (only meaningful for one that's currently disconnected — a
    /// connected device would just be re-added by the next `syncKnownDevices`).
    func remove(uid: String) {
        var list = priorityList
        guard let index = list.firstIndex(where: { $0.uid == uid }) else { return }
        list.remove(at: index)
        persist(list)
        postChange()
    }

    /// Move a device to the front of the priority order and turn off system-default mode —
    /// the "use this microphone" quick action from the menu bar.
    func prioritize(uid: String) {
        var list = priorityList
        guard let index = list.firstIndex(where: { $0.uid == uid }) else { return }
        let item = list.remove(at: index)
        list.insert(item, at: 0)
        PreferencesStore.shared.set(false, forKey: useSystemDefaultKey)
        persist(list)
        postChange()
    }

    // MARK: - Device-change observation

    private func startObservingDeviceChanges() {
        var devicesAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.syncKnownDevices()
                self.postChange()
            }
        }
        deviceListListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &devicesAddress, DispatchQueue.main, listener)

        var defaultAddress = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultInputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultListener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshSnapshot()
                if self.useSystemDefault {
                    self.postChange()
                }
            }
        }
        defaultDeviceListener = defaultListener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultAddress, DispatchQueue.main, defaultListener)
    }

    private func postChange() {
        NotificationCenter.default.post(name: Self.selectedDeviceDidChangeNotification, object: self)
    }

    // MARK: - Migration

    /// Carry the old single-device selection into the new model: a stored UID becomes the
    /// sole prioritized device (system default off); its absence keeps system default on.
    private func migrateLegacySelectionIfNeeded() {
        guard PreferencesStore.shared.object(forKey: useSystemDefaultKey) == nil,
              PreferencesStore.shared.object(forKey: priorityListKey) == nil else {
            return
        }

        if let legacyUID = PreferencesStore.shared.string(forKey: legacyDeviceUIDKey) {
            let name = (try? AudioInputDeviceManager.inputDevices())?
                .first(where: { $0.uid == legacyUID })?.name ?? legacyUID
            persist([KnownMicrophone(uid: legacyUID, name: name)])
            PreferencesStore.shared.set(false, forKey: useSystemDefaultKey)
        } else {
            PreferencesStore.shared.set(true, forKey: useSystemDefaultKey)
        }
        PreferencesStore.shared.removeObject(forKey: legacyDeviceUIDKey)
    }
}

/// Stores small secrets (the AssemblyAI API key) in an AES-GCM encrypted file under
/// Application Support. The encryption key is derived from this Mac's hardware UUID, so
/// the file is bound to the machine and not human-readable. Unlike the Keychain, reading
/// it never triggers a permission prompt — even for unsigned development builds.
///
/// Note: this is machine-bound encryption, not Keychain-grade protection. Another process
/// running as the same user could in principle re-derive the key; the goal here is "not
/// stored in plaintext, no prompts," which the Keychain made painful during development.
