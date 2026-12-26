import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import LoraVoiceCore
import SwiftUI

protocol Transcribing: AnyObject {
    /// Whether the engine can transcribe immediately, without a slow first-use setup.
    /// Used to show a "Preparing model…" indicator instead of "Transcribing…" while
    /// setup is still pending.
    var isReady: Bool { get }
    func prewarm() async throws
    func transcribe(_ audio: RecordedAudio) async throws -> String
    @MainActor func stop()

    // MARK: - Live upload (optional)
    //
    // Engines that can consume audio WHILE the user is still speaking (AssemblyAI Dictation
    // streams the request body during recording) only have to send the tail at stop, which keeps
    // perceived latency low. Engines without it keep the default no-op implementations below.

    /// Whether this engine can consume audio live during recording.
    var supportsLiveStreaming: Bool { get }
    /// Resets streaming state for a new recording. Only called when `isReady`.
    @MainActor func beginLiveTranscription() async throws
    /// Optional synchronous fast path for engines whose live session opens without awaiting
    /// network handshakes (e.g. HTTP streamed upload). Returns `true` if started immediately,
    /// skipping the extra `Task` hop so quick recordings never miss the live path.
    @MainActor func beginLiveTranscriptionImmediately() throws -> Bool
    /// Feeds a chunk of mono Float32 mic samples captured during recording.
    @MainActor func appendLiveAudio(_ samples: [Float], sampleRate: Double)
    /// Ends the live upload and returns the transcript for the whole recording.
    @MainActor func finishLiveTranscription() async throws -> String
    /// Discards the in-flight streaming session (recording canceled).
    @MainActor func cancelLiveTranscription() async

    /// Registers a handler called on the main actor with partial transcript text, for live
    /// display in the recording window. Engines without partial results ignore it.
    @MainActor func setLiveTranscriptHandler(_ handler: ((String) -> Void)?)

    /// The nearby text and recent dictations for the next request (`stt_prompt`).
    @MainActor var dictationContext: DictationContext { get set }

    /// Optional network/server timing breakdown from the most recent transcription call.
    @MainActor var lastTranscriptionDiagnostics: ProviderTranscriptionDiagnostics? { get }
}

extension Transcribing {
    var supportsLiveStreaming: Bool { false }
    func beginLiveTranscription() async throws {}
    func beginLiveTranscriptionImmediately() throws -> Bool { false }
    func appendLiveAudio(_ samples: [Float], sampleRate: Double) {}
    func finishLiveTranscription() async throws -> String {
        throw LoraVoiceError.transcriptionFailed("Live streaming is not supported by this model")
    }
    func cancelLiveTranscription() async {}
    func setLiveTranscriptHandler(_ handler: ((String) -> Void)?) {}
    var lastTranscriptionDiagnostics: ProviderTranscriptionDiagnostics? { nil }
}

