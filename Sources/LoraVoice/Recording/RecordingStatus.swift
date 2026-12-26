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

@MainActor
final class RecordingStatus: ObservableObject {
    @Published var phase: RecordingPhase = .idle
    @Published var audioLevel: Double = 0
    @Published var recordingRunID = UUID()
    /// The app the transcript will be pasted into. Seeded when recording starts and updated
    /// live as you switch apps, so the indicator always shows where dictation will land.
    @Published var targetAppName: String = ""
    /// Bundle id of the target app, used to pick a per-app prompt override at paste time.
    @Published var targetAppBundleID: String = ""
    /// Display name of the transcription model in use (shown top-right in the indicator).
    @Published var modelName: String = ""
    /// Display name of the microphone used for the current recording.
    @Published var microphoneName: String = ""
    func beginRecordingRun() {
        audioLevel = 0
        phase = .recording
        recordingRunID = UUID()
    }

    func endRecordingRun() {
        audioLevel = 0
        phase = .idle
    }

    func updateAudioLevel(_ level: Double) {
        let next = min(max(level, 0), 1)
        if next != audioLevel { audioLevel = next }
    }
}
