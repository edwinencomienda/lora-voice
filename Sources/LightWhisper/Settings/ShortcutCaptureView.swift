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

final class ShortcutCaptureView: NSView {
    private let onCapture: (KeyboardShortcut) -> Void

    init(onCapture: @escaping (KeyboardShortcut) -> Void) {
        self.onCapture = onCapture
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) {
        nil
    }

    override var acceptsFirstResponder: Bool {
        true
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
    }

    // Tracks the largest set of modifiers held during the current gesture, so a
    // modifier-only shortcut can be reported when they're all released without a key.
    private var peakModifiers: Set<ActiveModifier> = []
    private var keyCapturedThisGesture = false

    override func keyDown(with event: NSEvent) {
        let active = KeyboardShortcut.activeModifiers(rawFlags: UInt64(event.modifierFlags.rawValue))
        let keyCode = UInt32(event.keyCode)
        guard !active.isEmpty || KeyboardShortcut.canUseWithoutModifiers(keyCode: keyCode) else {
            // Most bare keys are too easy to fire by accident. The navigation-key allowlist
            // is intentionally small and lives with the shortcut model.
            NSSound.beep()
            return
        }

        keyCapturedThisGesture = true
        onCapture(KeyboardShortcut(active: active, keyCode: keyCode))
    }

    override func flagsChanged(with event: NSEvent) {
        let active = KeyboardShortcut.activeModifiers(rawFlags: UInt64(event.modifierFlags.rawValue))
        if active.isEmpty {
            // Gesture ended. If no regular key was pressed, treat it as modifier-only.
            if !keyCapturedThisGesture && !peakModifiers.isEmpty {
                onCapture(KeyboardShortcut(active: peakModifiers, keyCode: nil))
            }
            peakModifiers = []
            keyCapturedThisGesture = false
        } else if active.count > peakModifiers.count {
            peakModifiers = active
        }
    }
}
