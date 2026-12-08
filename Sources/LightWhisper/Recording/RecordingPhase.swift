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

enum RecordingPhase {
    case idle
    case recording
    case preparingModel
    case transcribing
}
