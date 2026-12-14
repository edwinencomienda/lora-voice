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
import LoraVoiceCore

@MainActor
final class HotKeyManager {
    private let shortcutStore: ShortcutStore
    private let onTrigger: () -> Void
    private let onPushToTalkPress: () -> Void
    private let onPushToTalkDoubleTap: () -> Void
    private let onPushToTalkRelease: () -> Void
    /// Called on an Escape key-down that isn't a configured shortcut. Returns true when it
    /// canceled something, in which case Escape is swallowed so the focused app never sees it.
    private let onEscape: () -> Bool
    // Invalidate an inferred paste position without retaining any keystrokes.
    private(set) var externalKeyCount: UInt64 = 0
    private var isEnabled = true
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var cachedShortcuts: [KeyboardShortcut] = [.defaultShortcut]
    private var cachedMode: ShortcutMode = .auto
    private var swallowedKeyCode: UInt32?
    private var previousActive: Set<ActiveModifier> = []
    private var accessibilityPollTimer: Timer?
    private var hasPromptedForAccessibility = false
    /// The push-to-talk shortcut currently held down, so its release can be reported.
    /// For combos this is the keyCode; for modifier-only triggers the release is the
    /// moment any required modifier is let go.
    private var heldPushToTalkShortcut: KeyboardShortcut?
    private var pushToTalkPressedAt: UInt64?

    init(
        shortcutStore: ShortcutStore,
        onTrigger: @escaping () -> Void,
        onPushToTalkPress: @escaping () -> Void = {},
        onPushToTalkDoubleTap: @escaping () -> Void = {},
        onPushToTalkRelease: @escaping () -> Void = {},
        onEscape: @escaping () -> Bool = { false }
    ) {
        self.shortcutStore = shortcutStore
        self.onTrigger = onTrigger
        self.onPushToTalkPress = onPushToTalkPress
        self.onPushToTalkDoubleTap = onPushToTalkDoubleTap
        self.onPushToTalkRelease = onPushToTalkRelease
        self.onEscape = onEscape
    }

    deinit {
        accessibilityPollTimer?.invalidate()
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: false)
            CFMachPortInvalidate(eventTap)
        }
    }

    /// Temporarily enable or disable the tap, e.g. while capturing a new shortcut in
    /// settings so existing shortcuts don't fire and interfere.
    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: enabled)
        }
    }

    /// Refresh the active shortcut list and make sure the tap is running.
    func register() {
        cachedShortcuts = shortcutStore.activeShortcuts
        cachedMode = shortcutStore.mode
        if eventTap == nil {
            if AXIsProcessTrusted() {
                installTap()
            } else {
                requestAccessibilityAndRetry()
            }
        }
        if let eventTap {
            CGEvent.tapEnable(tap: eventTap, enable: isEnabled)
        }
    }

    /// Event taps require Accessibility access, and macOS silently revokes the grant
    /// whenever the app's code signature changes (e.g. after a reinstall). Show the
    /// system prompt once, then poll until the user grants access and install the tap.
    private func requestAccessibilityAndRetry() {
        if !hasPromptedForAccessibility {
            hasPromptedForAccessibility = true
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
            NSLog("[Lora Voice] Accessibility access missing — prompted user; hotkeys will activate once granted")
        }
        guard accessibilityPollTimer == nil else { return }
        accessibilityPollTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, AXIsProcessTrusted() else { return }
                self.accessibilityPollTimer?.invalidate()
                self.accessibilityPollTimer = nil
                self.register()
                NSLog("[Lora Voice] Accessibility granted — hotkey event tap installed")
            }
        }
    }

    private func installTap() {
        let mask = CGEventMask((1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue) | (1 << CGEventType.flagsChanged.rawValue))
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let manager = Unmanaged<HotKeyManager>.fromOpaque(refcon).takeUnretainedValue()
            return manager.handle(type: type, event: event)
        }

        let refcon = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: refcon
        ) else {
            NSLog("[Lora Voice] Failed to create hotkey event tap — grant Accessibility access")
            return
        }

        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: isEnabled)
    }

    /// True while every modifier the shortcut requires is still among the live ones
    /// (subset check — unlike `modifiersMatch`, extra held modifiers don't matter here).
    private func modifiersStillHeld(_ shortcut: KeyboardShortcut, active: Set<ActiveModifier>) -> Bool {
        shortcut.modifiers.allSatisfy { required in
            active.contains { live in
                live.key == required.key && (required.side == .any || live.side == required.side)
            }
        }
    }

    private func pressShortcut(_ shortcut: KeyboardShortcut, timestamp: UInt64) {
        guard heldPushToTalkShortcut == nil else { return }
        heldPushToTalkShortcut = shortcut
        pushToTalkPressedAt = timestamp
        if cachedMode == .toggle {
            onTrigger()
        } else {
            onPushToTalkPress()
        }
    }

    private func releaseShortcut(_ shortcut: KeyboardShortcut, timestamp: UInt64) {
        guard heldPushToTalkShortcut == shortcut else { return }
        heldPushToTalkShortcut = nil
        let elapsed = ShortcutMode.elapsedSeconds(from: pushToTalkPressedAt ?? timestamp, to: timestamp)
        pushToTalkPressedAt = nil
        if cachedMode.shouldStopOnRelease(after: elapsed) {
            onPushToTalkRelease()
        } else if cachedMode == .auto {
            onPushToTalkDoubleTap() // Latch the current recording after a short tap.
        }
    }

    // Runs on the main run loop where the tap source is installed.
    nonisolated private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        MainActor.assumeIsolated {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let eventTap {
                    CGEvent.tapEnable(tap: eventTap, enable: isEnabled)
                }
                return Unmanaged.passUnretained(event)
            }

            let active = KeyboardShortcut.activeModifiers(rawFlags: event.flags.rawValue)

            if type == .flagsChanged {
                // A held push-to-talk trigger releases the moment any of its required
                // modifiers is let go (covers both modifier-only shortcuts and combos
                // whose modifier drops before the key does).
                if let held = heldPushToTalkShortcut, !modifiersStillHeld(held, active: active) {
                    releaseShortcut(held, timestamp: event.timestamp)
                }
                // Only fire on a press edge (a modifier was just added), never on release.
                let pressed = !active.subtracting(previousActive).isEmpty
                previousActive = active
                if pressed {
                    if let shortcut = cachedShortcuts.first(where: { $0.keyCode == nil && $0.modifiersMatch(active: active) }) {
                        pressShortcut(shortcut, timestamp: event.timestamp)
                    }
                }
                // Never swallow modifier changes — other apps still need them.
                return Unmanaged.passUnretained(event)
            }

            let keyCode = UInt32(event.getIntegerValueField(.keyboardEventKeycode))

            if type == .keyUp {
                if let held = heldPushToTalkShortcut, held.keyCode == keyCode {
                    releaseShortcut(held, timestamp: event.timestamp)
                }
                if swallowedKeyCode == keyCode {
                    swallowedKeyCode = nil
                    return nil
                }
                return Unmanaged.passUnretained(event)
            }

            guard event.getIntegerValueField(.keyboardEventAutorepeat) == 0 else {
                return swallowedKeyCode == keyCode ? nil : Unmanaged.passUnretained(event)
            }

            if let shortcut = cachedShortcuts.first(where: { $0.keyCode == keyCode && $0.modifiersMatch(active: active) }) {
                swallowedKeyCode = keyCode
                pressShortcut(shortcut, timestamp: event.timestamp)
                return nil
            }

            if event.getIntegerValueField(.eventSourceUnixProcessID) != Int64(getpid()) {
                externalKeyCount &+= 1
            }

            // Escape cancels dictation. It lives in this tap (rather than a separate one) so it
            // gets the same Accessibility retry: a tap created before access is granted fails,
            // and Escape would otherwise stay dead until the app relaunched.
            if keyCode == UInt32(kVK_Escape), onEscape() {
                swallowedKeyCode = keyCode
                return nil
            }

            return Unmanaged.passUnretained(event)
        }
    }
}
