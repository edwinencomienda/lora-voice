import CTinyASR
import Darwin
import Foundation
import LoraVoiceCore

/// A loaded TinyASR English model. All calls into the library run on one private queue, so the
/// recognizer is safe to share and never blocks the caller's thread.
public final class TinyASRRecognizer: @unchecked Sendable {
    public struct Failure: LocalizedError {
        public let errorDescription: String?
    }

    private let queue = DispatchQueue(label: "com.edwinencomienda.loravoice.tinyasr", qos: .userInitiated)
    /// Only touched on `queue`.
    private var models: OpaquePointer?
    private let directory: URL

    /// `directory` holds `en.tzf`, `silero_vad.onnx` and `tinypar.tpar` (scripts/build-tinyasr.sh).
    public init(modelDirectory: URL) {
        directory = modelDirectory
    }

    deinit {
        if let models { tinyasr_free(models) }
    }

    public func load() async throws {
        try await run { _ = try self.loadedModels() }
    }

    /// Transcribes 16 kHz mono samples. `vocabulary` biases recognition toward those words.
    public func transcribe(_ samples: [Float], vocabulary: [String] = []) async throws -> String {
        try await run {
            let models = try self.loadedModels()
            var error = [CChar](repeating: 0, count: 512)
            guard let file = tinyasr_file_new(models, "en", 0, &error, error.count) else {
                throw Self.failure(error)
            }
            defer { tinyasr_file_free(file) }
            if !vocabulary.isEmpty {
                tinyasr_file_set_context(file, vocabulary.joined(separator: ", "), nil, nil, 0)
            }
            samples.withUnsafeBufferPointer { tinyasr_file_push(file, $0.baseAddress, $0.count) }
            tinyasr_file_finish(file)
            var words: [TinyASRText.Word] = []
            while let json = tinyasr_file_next(file) {
                words += TinyASRText.words(fromJSON: String(cString: json))
            }
            return TinyASRText.assemble(words)
        }
    }

    private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { continuation.resume(with: Result(catching: work)) }
        }
    }

    private func loadedModels() throws -> OpaquePointer {
        if let models { return models }
        var error = [CChar](repeating: 0, count: 512)
        let asr = directory.appendingPathComponent("en.tzf").path
        let vad = directory.appendingPathComponent("silero_vad.onnx").path
        guard let loaded = tinyasr_load_file(asr, vad, &error, error.count) else {
            throw Self.failure(error)
        }
        // Paragraph breaks are optional; dictation still works without them.
        _ = tinyasr_set_para_file(loaded, directory.appendingPathComponent("tinypar.tpar").path, &error, error.count)
        tinyasr_set_threads(loaded, Self.performanceCores())
        models = loaded
        return loaded
    }

    private static func performanceCores() -> UInt32 {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0, count > 0 else { return 1 }
        return UInt32(min(count, 4))
    }

    private static func failure(_ buffer: [CChar]) -> Failure {
        let message = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return Failure(errorDescription: "Offline transcription failed: \(message)")
    }
}
