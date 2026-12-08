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

enum AudioInputDeviceManager {
    struct DeviceSnapshot {
        let inputDevices: [AudioInputDevice]
        let defaultInputDevice: AudioInputDevice?
        let virtualInputDeviceUIDs: Set<String>
    }

    /// Reads all CoreAudio input devices, virtual UIDs, and the current system default input
    /// in a single CoreAudio sweep so callers don't repeat expensive `coreaudiod` IPC calls.
    static func snapshot() throws -> DeviceSnapshot {
        let raw = try allInputDevices()
        let physical = raw
            .filter { !$0.isVirtual }
            .map { AudioInputDevice(id: $0.id, uid: $0.uid, name: $0.name, isBluetooth: $0.isBluetooth) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        let virtualUIDs = Set(raw.filter(\.isVirtual).map(\.uid))

        var defaultDevice: AudioInputDevice?
        if let defaultID = defaultInputDeviceID() {
            defaultDevice = physical.first(where: { $0.id == defaultID })
        }

        return DeviceSnapshot(
            inputDevices: physical,
            defaultInputDevice: defaultDevice,
            virtualInputDeviceUIDs: virtualUIDs
        )
    }

    /// Physical input devices only — built-in, USB, Bluetooth, Continuity, etc. Virtual and
    /// aggregate devices (BlackHole, Loom/Teams/Zoom audio, CADefaultDeviceAggregate) are
    /// excluded so the microphone list shows real hardware the user can speak into.
    static func inputDevices() throws -> [AudioInputDevice] {
        try allInputDevices()
            .filter { !$0.isVirtual }
            .map { AudioInputDevice(id: $0.id, uid: $0.uid, name: $0.name, isBluetooth: $0.isBluetooth) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// UIDs of input devices currently present that are virtual/aggregate — used to prune
    /// such devices out of a saved priority list.
    static func presentVirtualInputDeviceUIDs() -> Set<String> {
        let devices = (try? allInputDevices()) ?? []
        return Set(devices.filter(\.isVirtual).map(\.uid))
    }

    static func defaultInputDevice() throws -> AudioInputDevice? {
        guard let deviceID = defaultInputDeviceID() else {
            return nil
        }

        guard let device = try allInputDevices().first(where: { $0.id == deviceID && !$0.isVirtual }) else {
            return nil
        }
        return AudioInputDevice(id: device.id, uid: device.uid, name: device.name, isBluetooth: device.isBluetooth)
    }

    private static func defaultInputDeviceID() -> AudioDeviceID? {
        var address = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwarePropertyDefaultInputDevice),
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )

        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var dataSize = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &deviceID)
        guard status == noErr, deviceID != kAudioObjectUnknown else {
            return nil
        }
        return deviceID
    }

    private struct RawInputDevice {
        let id: AudioDeviceID
        let uid: String
        let name: String
        let isVirtual: Bool
        let isBluetooth: Bool
    }

    private static func allInputDevices() throws -> [RawInputDevice] {
        var address = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioHardwarePropertyDevices),
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        var status = AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize)
        guard status == noErr else {
            throw LightWhisperError.audioDeviceLookupFailed(status)
        }

        let count = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
        var ids = [AudioDeviceID](repeating: 0, count: count)
        status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &dataSize, &ids)
        guard status == noErr else {
            throw LightWhisperError.audioDeviceLookupFailed(status)
        }

        return ids.compactMap { id in
            guard hasInputStreams(deviceID: id),
                  let uid = stringProperty(deviceID: id, selector: kAudioDevicePropertyDeviceUID),
                  let name = stringProperty(deviceID: id, selector: kAudioObjectPropertyName) else {
                return nil
            }

            let transport = transportType(deviceID: id)
            let isVirtual = transport == kAudioDeviceTransportTypeVirtual || transport == kAudioDeviceTransportTypeAggregate
            let isBluetooth = transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE
            return RawInputDevice(id: id, uid: uid, name: name, isVirtual: isVirtual, isBluetooth: isBluetooth)
        }
    }

    /// True when the recording target is a Bluetooth mic. `nil` means the current macOS
    /// default input device.
    static func isBluetoothInputDevice(uid: String?) -> Bool {
        if let uid {
            guard let device = (try? allInputDevices().first { $0.uid == uid }) else { return false }
            return isBluetooth(deviceID: device.id)
        }

        guard let device = try? defaultInputDevice() else { return false }
        return isBluetooth(deviceID: device.id)
    }

    /// True for Bluetooth mics. Recording from these forces the device into mono hands-free
    /// (HFP) mode, so the app must not touch their input gain — see `InputVolumeController`.
    static func isBluetooth(deviceID: AudioDeviceID) -> Bool {
        switch transportType(deviceID: deviceID) {
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            return true
        default:
            return false
        }
    }

    private static func transportType(deviceID: AudioDeviceID) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioDevicePropertyTransportType),
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )

        var transportType: UInt32 = 0
        var dataSize = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, &transportType)
        guard status == noErr else { return nil }
        return transportType
    }

    private static func hasInputStreams(deviceID: AudioDeviceID) -> Bool {
        var address = AudioObjectPropertyAddress(
            mSelector: AudioObjectPropertySelector(kAudioDevicePropertyStreams),
            mScope: AudioObjectPropertyScope(kAudioDevicePropertyScopeInput),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )

        var dataSize: UInt32 = 0
        let status = AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize)
        return status == noErr && dataSize > 0
    }

    private static func stringProperty(deviceID: AudioDeviceID, selector: AudioObjectPropertySelector) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: AudioObjectPropertyScope(kAudioObjectPropertyScopeGlobal),
            mElement: AudioObjectPropertyElement(kAudioObjectPropertyElementMain)
        )

        var value: CFString = "" as CFString
        var dataSize = UInt32(MemoryLayout<CFString>.size)
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, pointer)
        }

        guard status == noErr else {
            return nil
        }

        return value as String
    }
}

