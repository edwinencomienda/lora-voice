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

/// What LightWhisper's local text pass did to AssemblyAI's output before pasting.
/// AssemblyAI Dictation already cleans up the transcript; this only tracks the small local pass
/// (whitespace, stray fillers, trailing period).
enum PostProcessingStatus: String, Codable {
    case notRun          // local cleanup made no changes
    case basicCleaned    // local cleanup changed the text
    // Legacy values written by earlier versions that had optional AI post-processing.
    // Kept so saved history keeps decoding; never produced anymore.
    case skippedShort
    case cleaned
    case noChanges
    case failed
}
