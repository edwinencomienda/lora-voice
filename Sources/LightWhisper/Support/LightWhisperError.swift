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

enum LightWhisperError: LocalizedError {
    case microphonePermissionDenied
    case notRecording
    case transcriptionFailed(String)
    case audioDeviceLookupFailed(OSStatus)
    case audioDeviceSelectionFailed(OSStatus)
    case selectedMicrophoneMissing
    case noAudioCaptured
    case audioQueueSetupFailed(OSStatus)
    case audioQueueStartFailed(OSStatus)

    var errorDescription: String? {
        switch self {
        case .microphonePermissionDenied:
            return "Microphone access was denied."
        case .notRecording:
            return "There is no active recording to stop."
        case .transcriptionFailed(let message):
            return message
        case .audioDeviceLookupFailed(let status):
            return "Could not read microphone devices. CoreAudio status: \(status)."
        case .audioDeviceSelectionFailed(let status):
            return "Could not use the selected microphone. CoreAudio status: \(status)."
        case .selectedMicrophoneMissing:
            return "The selected microphone is no longer available."
        case .noAudioCaptured:
            return "No audio was captured. Start recording, wait at least a second, then stop."
        case .audioQueueSetupFailed(let status):
            return "Could not prepare microphone recording. AudioQueue status: \(status)."
        case .audioQueueStartFailed(let status):
            return "Could not start microphone recording. AudioQueue status: \(status)."
        }
    }
}
