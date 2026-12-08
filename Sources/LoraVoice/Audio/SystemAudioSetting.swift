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

enum SystemAudioSetting: String, CaseIterable, Identifiable {
    case off
    case lower
    case mute

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .off:
            return "Do nothing"
        case .lower:
            return "Lower"
        case .mute:
            return "Mute"
        }
    }
}

/// Mutes or lowers system output volume while recording, then restores it with a
/// smooth fade-up. Ported from Beyond Whisper: keeps the last valid output volume,
/// survives rapid start→stop→start via an operation id, self-heals if volume stays
/// stuck muted/lowered after restore, and recovers on launch if the app quit mid-duck.
