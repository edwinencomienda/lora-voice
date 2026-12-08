import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import LightWhisperCore
import SwiftUI

struct KeyboardShortcut: Codable, Equatable, CustomStringConvertible {
    let modifiers: [ShortcutModifier]
    let keyCode: UInt32?

    static let defaultShortcut = KeyboardShortcut(
        modifiers: [ShortcutModifier(key: .option, side: .any)],
        keyCode: UInt32(kVK_Space)
    )

    init(modifiers: [ShortcutModifier], keyCode: UInt32?) {
        self.modifiers = modifiers.sorted { lhs, rhs in
            lhs.key.sortOrder < rhs.key.sortOrder
        }
        self.keyCode = keyCode
    }

    /// Build from the set of modifiers currently held during shortcut capture.
    init(active: Set<ActiveModifier>, keyCode: UInt32?) {
        self.init(
            modifiers: active.map { ShortcutModifier(key: $0.key, side: $0.side) },
            keyCode: keyCode
        )
    }

    static func canUseWithoutModifiers(keyCode: UInt32) -> Bool {
        ShortcutKeyPolicy.canUseWithoutModifiers(keyCode: keyCode)
    }

    // MARK: Codable (with migration from the legacy Carbon-mask format)

    enum CodingKeys: String, CodingKey {
        case modifiers
        case keyCode
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        if let mods = try? container.decode([ShortcutModifier].self, forKey: .modifiers) {
            self.init(
                modifiers: mods,
                keyCode: try? container.decodeIfPresent(UInt32.self, forKey: .keyCode)
            )
        } else {
            // Legacy format: modifiers was a Carbon modifier mask, keyCode required.
            let mask = (try? container.decode(UInt32.self, forKey: .modifiers)) ?? 0
            let code = try? container.decode(UInt32.self, forKey: .keyCode)
            self.init(modifiers: KeyboardShortcut.modifiers(fromCarbonMask: mask), keyCode: code)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(modifiers, forKey: .modifiers)
        try container.encodeIfPresent(keyCode, forKey: .keyCode)
    }

    private static func modifiers(fromCarbonMask mask: UInt32) -> [ShortcutModifier] {
        var result: [ShortcutModifier] = []
        if mask & UInt32(controlKey) != 0 { result.append(ShortcutModifier(key: .control, side: .any)) }
        if mask & UInt32(optionKey) != 0 { result.append(ShortcutModifier(key: .option, side: .any)) }
        if mask & UInt32(shiftKey) != 0 { result.append(ShortcutModifier(key: .shift, side: .any)) }
        if mask & UInt32(cmdKey) != 0 { result.append(ShortcutModifier(key: .command, side: .any)) }
        return result
    }

    // MARK: Matching

    /// True when the live modifiers exactly satisfy this shortcut's modifiers (same keys,
    /// same count, each on the required side or either side when `.any`).
    func modifiersMatch(active: Set<ActiveModifier>) -> Bool {
        guard active.count == modifiers.count else {
            return false
        }

        for required in modifiers {
            let satisfied = active.contains { live in
                live.key == required.key && (required.side == .any || live.side == required.side)
            }
            if !satisfied {
                return false
            }
        }

        return true
    }

    // MARK: Device-flag decoding

    /// Decode the concrete (left/right) modifier keys held down from a raw event flags
    /// value. The device-dependent bits below are stable across CGEvent and NSEvent.
    static func activeModifiers(rawFlags: UInt64) -> Set<ActiveModifier> {
        var result: Set<ActiveModifier> = []
        func has(_ mask: UInt64) -> Bool { rawFlags & mask != 0 }

        if has(0x0000_0001) { result.insert(ActiveModifier(key: .control, side: .left)) }
        if has(0x0000_2000) { result.insert(ActiveModifier(key: .control, side: .right)) }
        if has(0x0000_0020) { result.insert(ActiveModifier(key: .option, side: .left)) }
        if has(0x0000_0040) { result.insert(ActiveModifier(key: .option, side: .right)) }
        if has(0x0000_0002) { result.insert(ActiveModifier(key: .shift, side: .left)) }
        if has(0x0000_0004) { result.insert(ActiveModifier(key: .shift, side: .right)) }
        if has(0x0000_0008) { result.insert(ActiveModifier(key: .command, side: .left)) }
        if has(0x0000_0010) { result.insert(ActiveModifier(key: .command, side: .right)) }
        return result
    }

    var description: String {
        let mods = modifiers.map { "\($0.side.prefix)\($0.key.symbol)" }.joined()
        guard let keyCode else {
            return mods.isEmpty ? "None" : mods
        }

        return "\(mods)\(Self.keyDescription(for: keyCode))"
    }

    private static func keyDescription(for keyCode: UInt32) -> String {
        switch Int(keyCode) {
        case kVK_Space:
            return "Space"
        case kVK_Return:
            return "Return"
        case kVK_Escape:
            return "Escape"
        default:
            return KeyCodeNames.names[Int(keyCode)] ?? "Key \(keyCode)"
        }
    }
}
