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
    /// Live transcript text from a streaming engine, updated as you speak. Empty when the
    /// engine doesn't stream text, so the indicator falls back to the waveform.
    @Published var liveTranscript: String = ""
    /// Whether the active recording can show live transcript text as audio streams in.
    @Published var supportsLiveTranscript: Bool = false

    func beginRecordingRun() {
        audioLevel = 0
        phase = .recording
        recordingRunID = UUID()
        liveTranscript = ""
    }

    func endRecordingRun() {
        audioLevel = 0
        phase = .idle
        liveTranscript = ""
        supportsLiveTranscript = false
    }

    func updateAudioLevel(_ level: Double) {
        // Store the raw level; the visualizer applies its own fast-attack / quick-decay
        // envelope per frame so it reacts snappily like a radio VU meter.
        audioLevel = min(max(level, 0), 1)
    }
}
