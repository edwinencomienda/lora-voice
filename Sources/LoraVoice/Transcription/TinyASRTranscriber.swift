import Foundation
import LoraVoiceCore
import LoraVoiceTinyASR

/// Offline mode: transcribes the finished recording on this Mac with TinyASR. No live captions,
/// no network, and none of AssemblyAI's rewrite.
final class TinyASRTranscriber: @MainActor Transcribing {
    private let settings: AppSettings
    private let recognizer = TinyASRRecognizer(
        modelDirectory: (Bundle.loraVoiceResources.resourceURL ?? Bundle.loraVoiceResources.bundleURL)
            .appendingPathComponent("Resources/TinyASR")
    )
    private(set) var isReady = false
    /// Nearby text isn't used offline.
    @MainActor var dictationContext = DictationContext()
    var lastTranscriptionDiagnostics: ProviderTranscriptionDiagnostics? { nil }

    init(settings: AppSettings) {
        self.settings = settings
    }

    func prewarm() async throws {
        try await recognizer.load()
        isReady = true
    }

    func transcribe(_ audio: RecordedAudio) async throws -> String {
        let vocabulary = await MainActor.run { settings.speechKeyterms }
        return try await recognizer.transcribe(audio.samples, vocabulary: vocabulary)
    }

    @MainActor func stop() {}
}
