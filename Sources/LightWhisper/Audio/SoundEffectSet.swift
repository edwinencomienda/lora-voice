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

/// Raw values are persisted in UserDefaults, so they keep their original numbers
/// (a saved 6 becomes Sound 1 and a saved 10 becomes Sound 2). Unknown stored values fall back to `.sound1`.
enum SoundEffectSet: Int, CaseIterable, Identifiable {
    case sound1 = 6
    case sound2 = 10

    var id: Int { rawValue }

    var displayName: String {
        switch self {
        case .sound1: return "Sound 1"
        case .sound2: return "Sound 2"
        }
    }

    func resource(isStart: Bool) -> (name: String, ext: String) {
        switch self {
        case .sound1: return (isStart ? "sound1-start" : "sound1-stop", "wav")
        case .sound2: return (isStart ? "sound2-start" : "sound2-stop", "wav")
        }
    }
}
