import Foundation

/// Provider-level network and server timing breakdown for a single transcription request.
struct ProviderTranscriptionDiagnostics: Codable, Equatable, Sendable {
    let path: String?
    let networkProtocol: String?
    let reusedConnection: Bool?
    let dnsMs: Double?
    let connectMs: Double?
    let tlsMs: Double?
    /// Milliseconds from enqueuing EOF (`session.finish()`) until `URLSession` finished
    /// writing the final request bytes (`requestEndDate`).
    let eofToRequestEndMs: Double?
    /// Milliseconds from `requestEndDate` until first response byte (`responseStartDate`).
    let requestEndToFirstByteMs: Double?
    /// Milliseconds from `responseStartDate` to `responseEndDate`.
    let responseBodyMs: Double?
    /// Provider wall-clock time from `finishLiveTranscription()` / `transcribe()` start to parsed response.
    let providerWaitMs: Double?
    let serverRequestMs: Double?
    let serverSyncMs: Double?
    let serverAuthMs: Double?
    let cleanupUsed: Bool?
    /// Low-confidence words also present in the returned text. Older records have none.
    let uncertainTerms: Set<String>?
}

/// End-to-end per-stage timing breakdown for diagnosing dictation latency.
struct DictationDiagnostics: Codable, Equatable, Sendable {
    let micStartMs: Double?
    /// `"warm"`, `"prepared"`, or `"cold"`.
    let micStartPath: String?
    let isBluetoothMic: Bool?
    /// Milliseconds from recording request until the first non-zero audio frame arrived.
    let firstAudioMs: Double?
    /// Milliseconds of leading all-zero frames skipped while Bluetooth SCO negotiated.
    let leadingZeroMs: Double?
    let watchdogRebuilds: Int?
    let liveStartMs: Double?
    let tailSettingMs: Int?
    let tailActualMs: Double?
    let drainMs: Double?
    let recorderStopMs: Double?
    let wasLive: Bool?
    let provider: ProviderTranscriptionDiagnostics?
    let localTextMs: Double?
    let clipboardWaitMs: Double?
    let clipboardSnapshotHit: Bool?
    let pasteMs: Double?
}

struct TranscriptHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let createdAt: Date
    let transcript: String
    let rawTranscript: String
    let modelName: String?
    /// Whether Lora Voice's local text cleanup changed AssemblyAI's output. The key name is
    /// kept so history saved by earlier versions still decodes.
    let postProcessingStatus: PostProcessingStatus
    let recordingPath: String
    let transcriptionMilliseconds: Int
    let totalToPasteMilliseconds: Int
    /// Length of the recorded audio in seconds. Optional so history saved before this field
    /// existed still decodes (those older items just don't count toward usage totals).
    let audioDurationSeconds: Double?
    /// Optional per-stage latency diagnostics. Nil for older history items.
    let diagnostics: DictationDiagnostics?

    init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        transcript: String,
        rawTranscript: String,
        modelName: String? = nil,
        postProcessingStatus: PostProcessingStatus,
        recordingPath: String,
        transcriptionMilliseconds: Int,
        totalToPasteMilliseconds: Int,
        audioDurationSeconds: Double? = nil,
        diagnostics: DictationDiagnostics? = nil
    ) {
        self.id = id
        self.createdAt = createdAt
        self.transcript = transcript
        self.rawTranscript = rawTranscript
        self.modelName = modelName
        self.postProcessingStatus = postProcessingStatus
        self.recordingPath = recordingPath
        self.transcriptionMilliseconds = transcriptionMilliseconds
        self.totalToPasteMilliseconds = totalToPasteMilliseconds
        self.audioDurationSeconds = audioDurationSeconds
        self.diagnostics = diagnostics
    }
}
