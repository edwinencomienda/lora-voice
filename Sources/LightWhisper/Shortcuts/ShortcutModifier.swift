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

struct ShortcutModifier: Codable, Equatable {
    let key: ModifierKey
    let side: ModifierSide
}

/// A modifier key actually held down right now, with the concrete side detected from
/// the hardware (left or right). Used to match against stored shortcuts.
