import AppKit
import Combine
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import SwiftUI
import LoraVoiceCore

final class ShortcutStore: ObservableObject {
    let objectWillChange = ObservableObjectPublisher()
    static let shared = ShortcutStore()
    private let unifiedShortcutKey = "unifiedRecordingShortcut"
    private let modeKey = "recordingShortcutMode"

    private let unifiedShortcutsKey = "unifiedRecordingShortcuts"

    var activeShortcuts: [KeyboardShortcut] {
        get {
            if let data = PreferencesStore.shared.data(forKey: unifiedShortcutsKey),
               let saved = try? JSONDecoder().decode([KeyboardShortcut].self, from: data),
               !saved.isEmpty {
                return saved
            }

            // Preserve the most recently chosen shortcut, then restore older bindings.
            var result: [KeyboardShortcut] = []
            if let data = PreferencesStore.shared.data(forKey: unifiedShortcutKey),
               let primary = try? JSONDecoder().decode(KeyboardShortcut.self, from: data) {
                result.append(primary)
            }
            let oldShortcuts = storedLegacyShortcuts + pushToTalkShortcuts
            for shortcut in oldShortcuts where !result.contains(shortcut) {
                result.append(shortcut)
            }
            return result.isEmpty ? [.defaultShortcut] : result
        }
        set {
            objectWillChange.send()
            let value = newValue.isEmpty ? [KeyboardShortcut.defaultShortcut] : newValue
            PreferencesStore.shared.set(try? JSONEncoder().encode(value), forKey: unifiedShortcutsKey)
        }
    }

    var mode: ShortcutMode {
        get {
            if let value = PreferencesStore.shared.string(forKey: modeKey), let mode = ShortcutMode(rawValue: value) {
                return mode
            }
            // Existing installations keep their primary toggle shortcut's behavior.
            return PreferencesStore.shared.object(forKey: defaultsKey) != nil || PreferencesStore.shared.object(forKey: legacyDefaultsKey) != nil ? .toggle : .auto
        }
        set {
            objectWillChange.send()
            PreferencesStore.shared.set(newValue.rawValue, forKey: modeKey)
        }
    }

    private let defaultsKey = "recordingShortcuts"
    private let legacyDefaultsKey = "recordingShortcut"

    private let pushToTalkKey = "pushToTalkShortcuts"

    /// Push-to-talk shortcuts: press starts recording, release stops it. Separate from
    /// the hands-free (toggle) list; empty by default.
    var pushToTalkShortcuts: [KeyboardShortcut] {
        get {
            guard let data = PreferencesStore.shared.data(forKey: pushToTalkKey),
                  let shortcuts = try? JSONDecoder().decode([KeyboardShortcut].self, from: data)
            else { return [] }
            return shortcuts
        }
        set {
            PreferencesStore.shared.set(try? JSONEncoder().encode(newValue), forKey: pushToTalkKey)
        }
    }

    private var storedLegacyShortcuts: [KeyboardShortcut] {
        get {
            if let data = PreferencesStore.shared.data(forKey: defaultsKey),
               let shortcuts = try? JSONDecoder().decode([KeyboardShortcut].self, from: data),
               !shortcuts.isEmpty {
                return shortcuts
            }

            if let data = PreferencesStore.shared.data(forKey: legacyDefaultsKey),
               let shortcut = try? JSONDecoder().decode(KeyboardShortcut.self, from: data) {
                return [shortcut]
            }

            return []
        }
    }
}

/// Global hotkey manager backed by a CGEventTap. Unlike Carbon's RegisterEventHotKey,
/// the tap can read the device-dependent modifier bits, so it can tell left modifiers
/// from right ones and supports modifier-only shortcuts (e.g. tap Right ⌘).
