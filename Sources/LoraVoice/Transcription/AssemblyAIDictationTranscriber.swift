import AppKit
import Foundation
import LoraVoiceCore

/// Cloud transcription via AssemblyAI's **Dictation API** (Universal-3.5 Pro + built-in LLM cleanup).
///
/// Dictation is a single HTTP request that returns one final, already cleaned-up result — no live
/// partials and no separate post-processing step. Its speed trick is that the **upload** streams: we
/// open `POST https://dictation.us.assemblyai.com/v1/transcribe/live` when recording starts and write raw
/// 16 kHz PCM into the request body as it's captured, so by stop only the tail is left to send.
///
/// ## Request shape, as documented
/// - Auth: `Authorization: <api-key>` (raw key, no `Bearer`) — same key as the streaming model.
/// - Body: `multipart/form-data` with a `config` JSON part first, then an `audio` part
///   (`audio/pcm` needs `sample_rate` + `channels` in config; `audio/wav` reads them from the header).
/// - Response: `text` (verbatim) and `llm_response` (cleaned: fillers removed, self-corrections
///   resolved, punctuation). Cleanup runs by default; on a rewrite timeout (`llm_error`) we use `text`.
/// - We send a hardcoded `llm_instruction` (cleanup + grammar fixes). `stt_prompt` carries the
///   user's topic plus, when enabled, the text before the cursor and recent dictations, with
///   secrets removed first (`STTPrompt`, `SecretRedactor`). `keyterms_prompt` carries the
///   vocabulary plus words learned from history (`LearnedTerms`).
/// - Connection warming: we use a dedicated ephemeral `URLSession` and call `GET /warm` ahead of time
///   (at prewarm, wake, and bounded keep-alive while the mic is warm) — never inline before POST — so
///   the HTTP/2 socket is already open when recording starts, cutting ~400 ms off short/cold clips.
/// - Limits: 120 s on `/v1/transcribe/live`, 20 min on `/v1/transcribe`. Longer clips are rejected
///   with a clear error (the recording is still saved locally).
final class AssemblyAIDictationTranscriber: @MainActor Transcribing {
    private let settings: AppSettings
    /// US data-residency host. The global host routed us to an EU region (~265 ms TCP RTT vs ~188 ms
    /// for US from here), and every round trip after stop pays that difference.
    private let liveEndpoint = URL(string: "https://dictation.us.assemblyai.com/v1/transcribe/live")!
    /// Finished-recording endpoint supporting up to 20 minutes with the same Dictation cleanup.
    private let batchEndpoint = URL(string: "https://dictation.us.assemblyai.com/v1/transcribe")!
    private let warmEndpoint = URL(string: "https://dictation.us.assemblyai.com/warm")!
    /// Dedicated HTTP/2 session with no disk cache or cookie overhead, shared between `/warm`,
    /// `/v1/transcribe/live`, and `/v1/transcribe` so warmed connections are reused.
    private let httpSession: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.waitsForConnectivity = false
        config.networkServiceType = .responsiveData
        config.httpMaximumConnectionsPerHost = 2
        config.timeoutIntervalForRequest = 90
        config.timeoutIntervalForResource = 120
        return URLSession(configuration: config)
    }()
    /// Hardcoded rewrite for now: default cleanup plus grammar fixes. Replaces the default cleanup,
    /// so it restates the filler/self-correction/punctuation parts too.
    private static let llmInstruction = """
    Rewrite this dictation as a natural message in the speaker's voice.
    Remove filler sounds, false starts, and disposable opening phrases such as "so yeah", "all right, so basically", and "all right, perfect" when the message continues. For example, "So yeah, let's work on this project" becomes "Let's work on this project." Preserve meaningful greetings, thanks, acknowledgments, and contrast; keep them when they are the entire message or add meaning.
    Resolve self-corrections: when "I mean", "no wait", "actually", or "sorry" introduces a replacement for something just said, delete the replaced words and the correction marker, and integrate the replacement into the original sentence. Examples: "I think this is pretty nice right now. I mean, pretty good" becomes "I think this is pretty good right now." "I think it would be great if you could make this one amazing. I mean, pretty" becomes "I think it would be great if you could make this one pretty." "Send it Tuesday, no wait, Wednesday" becomes "Send it Wednesday." Keep "I mean" or "actually" when they add meaning or start the dictation without replacing earlier words.
    When the speaker says first, second, third, or number one, number two to enumerate points, always put each point on its own numbered line. Keep any spoken introduction before the list, including informal phrases such as "few things here", "a couple of points", or "I have two requests". Remove only filler around it. Keep greetings and closing text. Do not turn ordinary mentions of numbers into a list. Example: I have two requests. First, fix the login. Second, send the report. Thank you. becomes: I have two requests:
    1. Fix the login.
    2. Send the report.
    Thank you.
    Correct grammar and capitalization. Punctuate like someone typing a quick chat message: use periods and question marks, and as few commas as possible. Never use em dashes. End direct questions and clear question fragments with a question mark. Do not turn statements or headings into questions.
    Do not put a comma after reaction words, greetings, or openers such as okay, all right, perfect, awesome, hey, hello, good morning, yes, actually, basically, also, or so. Do not put commas around terms of address such as sir or guys. Do not put a comma before then, and, or a trailing -ing phrase in short instructions. Examples: "Okay, good" becomes "Okay good". "All right, perfect. Thank you" becomes "All right perfect. Thank you". "Hello, good afternoon, sir." becomes "Hello good afternoon sir." "Hey, can you help me?" becomes "Hey can you help me?" "Do the first one, then push and redeploy" becomes "Do the first one then push and redeploy". Keep a comma only between three or more list items or where removing it would change the meaning.
    Preserve the speaker's meaning, details, wording, and conversational tone. Do not answer, add information, summarize, or make the message overly formal. Return only the rewritten text.
    """
    private let sampleRate = 16_000
    /// Live upload rejects clips over 120 s; leave a little headroom.
    private static let maxLiveAudioSeconds: Double = 118
    /// Batch `/v1/transcribe` supports up to 20 minutes; leave headroom.
    private static let maxBatchAudioSeconds: Double = 1190
    /// Documented keyterm caps: 100 terms, 8000 characters total.
    private static let maxKeyterms = 100
    private static let maxKeytermChars = 8000
    /// Keep-alive cadence (35 s stays safely under typical 60 s ALB/NAT idle timeouts even with
    /// macOS timer coalescing).
    private static let warmKeepAliveIntervalSeconds: TimeInterval = 35
    /// Minimum active-session HTTP/2 keep-alive window after launch, wake, or a dictation,
    /// independent of keeping the microphone open (tiny 17-byte GET /warm avoids 650–1050 ms cold
    /// DNS+TCP+TLS handshakes on the next dictation).
    private static let minimumConnectionWarmWindowSeconds: TimeInterval = 15 * 60

    private var session: UploadSession?
    private var keepAliveTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private(set) var lastTranscriptionDiagnostics: ProviderTranscriptionDiagnostics?
    /// Set by the app before each dictation's request opens: what's on screen around the cursor
    /// and recent dictations. The topic is added from settings when the request is built.
    @MainActor var dictationContext = DictationContext()

    init(settings: AppSettings) {
        self.settings = settings
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                await self?.warmConnection()
                self?.scheduleConnectionKeepAlive()
            }
        }
    }

    deinit {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
        }
        keepAliveTask?.cancel()
        httpSession.invalidateAndCancel()
    }

    var isReady: Bool { true }
    var supportsLiveStreaming: Bool { true }

    func prewarm() async throws {
        await warmConnection()
        scheduleConnectionKeepAlive()
    }

    func stop() {
        session?.cancel()
        session = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
    }

    /// Opens or refreshes an HTTP/2 connection to the US Dictation host in the background.
    /// Never throws — if offline or timed out, the next dictation simply opens a fresh connection.
    private func warmConnection() async {
        var request = URLRequest(url: warmEndpoint)
        request.httpMethod = "GET"
        request.networkServiceType = .responsiveData
        request.timeoutInterval = 5
        _ = try? await httpSession.data(for: request)
    }

    /// Keeps the HTTP/2 connection warm for the active session window after launch, wake, or a
    /// dictation finishes, so dictations reuse the open socket with 0 ms DNS/TCP/TLS setup.
    private func scheduleConnectionKeepAlive() {
        keepAliveTask?.cancel()
        keepAliveTask = nil

        let warmDuration = max(Self.minimumConnectionWarmWindowSeconds, settings.microphoneWarmDuration.timeInterval)
        guard warmDuration > Self.warmKeepAliveIntervalSeconds else { return }

        let deadline = Date().addingTimeInterval(warmDuration)
        keepAliveTask = Task { @MainActor [weak self] in
            while !Task.isCancelled, Date() < deadline {
                let remaining = deadline.timeIntervalSinceNow
                let sleepSeconds = min(Self.warmKeepAliveIntervalSeconds, max(1, remaining))
                try? await Task.sleep(nanoseconds: UInt64(sleepSeconds * 1_000_000_000))
                guard !Task.isCancelled, Date() < deadline, let self else { break }
                // Skip if a live recording is already using the connection.
                guard self.session == nil else { continue }
                await self.warmConnection()
            }
        }
    }

    private func apiKey() throws -> String {
        let key = settings.assemblyAIApiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            throw LoraVoiceError.transcriptionFailed("Add your AssemblyAI API key in Lora Voice Settings → AssemblyAI to start dictating.")
        }
        return key
    }

    /// Dictation is configured for English for now.
    private let language = "en"

    @MainActor private func keyterms() -> [String] {
        var terms: [String] = []
        var seen = Set<String>()
        var chars = 0
        for raw in settings.speechKeyterms {
            let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !term.isEmpty, terms.count < Self.maxKeyterms, seen.insert(term.lowercased()).inserted else { continue }
            guard chars + term.count <= Self.maxKeytermChars else { break }
            terms.append(term)
            chars += term.count
        }
        return terms
    }

    /// The `config` JSON part. `pcm` = raw PCM upload (needs explicit format); false for WAV.
    @MainActor private func configJSON(pcm: Bool) -> Data {
        var config: [String: Any] = ["llm_instruction": Self.llmInstruction, "rewrite_mode": "fast"]
        if pcm {
            config["sample_rate"] = sampleRate
            config["channels"] = 1
        }
        config["language_codes"] = [language]
        var context = dictationContext
        context.description = settings.dictationTopicPrompt
        // Secrets are removed from every part inside `STTPrompt.text` before it's sent.
        if let prompt = STTPrompt.text(for: context) { config["stt_prompt"] = prompt }
        let terms = keyterms()
        if !terms.isEmpty { config["keyterms_prompt"] = terms }
        return (try? JSONSerialization.data(withJSONObject: config)) ?? Data("{}".utf8)
    }

    private func makeRequest(url: URL, key: String, boundary: String) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.networkServiceType = .responsiveData
        // AssemblyAI recommends ≥90 s (LLM rewrites have their own 5 s deadline).
        request.timeoutInterval = 90
        request.setValue(key, forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        return request
    }

    // MARK: - Multipart pieces

    private static func makeBoundary() -> String {
        "LoraVoice-\(UUID().uuidString)"
    }

    /// Everything before the audio bytes: the config part plus the audio part's headers.
    private static func multipartPrefix(boundary: String, config: Data, audioContentType: String, filename: String) -> Data {
        var data = Data()
        data.append(Data("--\(boundary)\r\n".utf8))
        data.append(Data("Content-Disposition: form-data; name=\"config\"\r\n".utf8))
        data.append(Data("Content-Type: application/json\r\n\r\n".utf8))
        data.append(config)
        data.append(Data("\r\n--\(boundary)\r\n".utf8))
        data.append(Data("Content-Disposition: form-data; name=\"audio\"; filename=\"\(filename)\"\r\n".utf8))
        data.append(Data("Content-Type: \(audioContentType)\r\n\r\n".utf8))
        return data
    }

    private static func multipartSuffix(boundary: String) -> Data {
        Data("\r\n--\(boundary)--\r\n".utf8)
    }

    // MARK: - Batch (fallback)

    /// Dictation rejects clips shorter than 80 ms; there's nothing to transcribe in them anyway.
    private static let minAudioSeconds: Double = 0.08
    /// Retries for rate-limit / capacity / upstream errors, per AssemblyAI's guidance.
    private static let maxBatchRetries = 2
    private static let retryableStatuses: Set<Int> = [429, 502, 503, 504]

    /// One-shot upload of the finished recording. Used when the live upload wasn't ready, failed,
    /// or exceeded `/v1/transcribe/live`'s 120 s limit (batch `/v1/transcribe` handles up to 20 min).
    func transcribe(_ audio: RecordedAudio) async throws -> String {
        if audio.duration < Self.minAudioSeconds { return "" }
        if audio.duration > Self.maxBatchAudioSeconds {
            throw LoraVoiceError.transcriptionFailed("This recording is \(Int(audio.duration / 60)) minutes long, which is over AssemblyAI Dictation's 20-minute limit. The audio was saved and can be found from the Home history.")
        }
        let key = try apiKey()
        let boundary = Self.makeBoundary()
        var body = Self.multipartPrefix(boundary: boundary, config: await configJSON(pcm: false), audioContentType: "audio/wav", filename: "audio.wav")
        body.append(audio.pcm16WavData())
        body.append(Self.multipartSuffix(boundary: boundary))

        var request = makeRequest(url: batchEndpoint, key: key, boundary: boundary)
        request.httpBody = body
        var attempt = 0
        while true {
            let started = Date()
            let metricsCollector = TaskMetricsCollector()
            let result: (Data, URLResponse)
            do {
                result = try await httpSession.data(for: request, delegate: metricsCollector)
            } catch {
                throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation request failed: \(error.localizedDescription)")
            }
            if let http = result.1 as? HTTPURLResponse,
               Self.retryableStatuses.contains(http.statusCode),
               attempt < Self.maxBatchRetries {
                attempt += 1
                let delay = Self.retryDelay(http, data: result.0, attempt: attempt)
                print("[Lora Voice] AssemblyAI Dictation HTTP \(http.statusCode); retry \(attempt)/\(Self.maxBatchRetries) in \(Int(delay * 1000))ms")
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                continue
            }
            scheduleConnectionKeepAlive()
            let parsed = try Self.parse(
                result.0,
                result.1,
                path: "batch",
                started: started,
                eofEnqueuedAt: nil,
                metrics: metricsCollector.transactionMetrics
            )
            await MainActor.run {
                self.lastTranscriptionDiagnostics = parsed.diagnostics
            }
            return parsed.text
        }
    }

    /// Honors `retry_after` (header or JSON body, seconds) when present, else exponential backoff.
    /// Capped so a dictation never hangs for long on a busy server.
    private static func retryDelay(_ http: HTTPURLResponse, data: Data, attempt: Int) -> TimeInterval {
        var seconds: Double?
        if let header = http.value(forHTTPHeaderField: "Retry-After") { seconds = Double(header) }
        if seconds == nil,
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            seconds = (json["retry_after"] as? Double) ?? (json["retry_after"] as? Int).map(Double.init)
        }
        let backoff = 0.5 * pow(2, Double(attempt - 1))
        return min(max(seconds ?? backoff, 0.1), 3)
    }

    // MARK: - Live (streamed upload)

    func beginLiveTranscriptionImmediately() throws -> Bool {
        session?.cancel()
        session = nil
        keepAliveTask?.cancel()
        keepAliveTask = nil
        let key = try apiKey()
        let boundary = Self.makeBoundary()
        let prefix = Self.multipartPrefix(boundary: boundary, config: configJSON(pcm: true), audioContentType: "audio/pcm", filename: "audio.pcm")
        session = UploadSession(
            httpSession: httpSession,
            request: makeRequest(url: liveEndpoint, key: key, boundary: boundary),
            prefix: prefix,
            boundary: boundary
        )
        return true
    }

    func beginLiveTranscription() async throws {
        _ = try beginLiveTranscriptionImmediately()
    }

    func appendLiveAudio(_ samples: [Float], sampleRate: Double) {
        guard let session, !session.unusable else { return }
        guard Int(sampleRate) == self.sampleRate else {
            // Config already declared 16 kHz; a different rate would garble the audio.
            session.markUnusable("unexpected sample rate \(Int(sampleRate)) Hz")
            return
        }
        session.sentSamples += samples.count
        if Double(session.sentSamples) / sampleRate > Self.maxLiveAudioSeconds {
            session.markUnusable("recording exceeded the 120s live Dictation limit")
            return
        }
        session.writeSamples(samples)
    }

    func finishLiveTranscription() async throws -> String {
        guard let session else {
            throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation live upload wasn't started.")
        }
        self.session = nil
        if let reason = session.unusableReason {
            session.cancel()
            throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation live upload unusable (\(reason)).")
        }
        let started = Date()
        // Enqueue the closing boundary + stream EOF immediately without bouncing back through
        // `@MainActor` via a continuation before awaiting the response.
        session.finish()
        let result: (Data, URLResponse)
        do {
            result = try await session.responseTask.value
        } catch {
            throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation request failed: \(error.localizedDescription)")
        }
        scheduleConnectionKeepAlive()
        let parsed = try Self.parse(
            result.0,
            result.1,
            path: "live",
            started: started,
            eofEnqueuedAt: started,
            metrics: session.metricsCollector.transactionMetrics
        )
        lastTranscriptionDiagnostics = parsed.diagnostics
        return parsed.text
    }

    func cancelLiveTranscription() async {
        session?.cancel()
        session = nil
    }

    // MARK: - Response

    private struct DictationResponse: Decodable {
        let text: String?
        let llm_response: String?
        let llm_error: String?
        let audio_duration_ms: Double?
        let request_time_ms: Double?
        let sync_time_ms: Double?
        let auth_time_ms: Double?
    }

    private static func roundTenths(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return (value * 10).rounded() / 10
    }

    private static func millisBetween(_ start: Date?, _ end: Date?) -> Double? {
        guard let start, let end else { return nil }
        return roundTenths(end.timeIntervalSince(start) * 1000)
    }

    /// Prefers the cleaned `llm_response`; falls back to verbatim `text` if cleanup failed or was empty.
    private static func parse(
        _ data: Data,
        _ response: URLResponse,
        path: String,
        started: Date,
        eofEnqueuedAt: Date?,
        metrics: URLSessionTaskTransactionMetrics?
    ) throws -> (text: String, diagnostics: ProviderTranscriptionDiagnostics) {
        guard let http = response as? HTTPURLResponse else {
            throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation returned an invalid response.")
        }
        guard (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            switch http.statusCode {
            case 404:
                // Dictation quirk: an invalid API key returns 404, not 401.
                throw LoraVoiceError.transcriptionFailed("AssemblyAI rejected the API key (Dictation returns 404 for an invalid key). Check the AssemblyAI key in Settings.")
            case 401:
                throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation received no API key. Add an AssemblyAI key in Settings.")
            default:
                throw LoraVoiceError.transcriptionFailed("AssemblyAI Dictation error \(http.statusCode): \(body)")
            }
        }
        guard let decoded = try? JSONDecoder().decode(DictationResponse.self, from: data) else {
            throw LoraVoiceError.transcriptionFailed("Could not parse AssemblyAI Dictation response.")
        }
        let verbatim = (decoded.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let cleaned = (decoded.llm_response ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let useCleaned = decoded.llm_error == nil && !cleaned.isEmpty
        let providerWaitMs = roundTenths(Date().timeIntervalSince(started) * 1000)
        let diagnostics = ProviderTranscriptionDiagnostics(
            path: path,
            networkProtocol: metrics?.networkProtocolName,
            reusedConnection: metrics?.isReusedConnection,
            dnsMs: millisBetween(metrics?.domainLookupStartDate, metrics?.domainLookupEndDate),
            connectMs: millisBetween(metrics?.connectStartDate, metrics?.connectEndDate),
            tlsMs: millisBetween(metrics?.secureConnectionStartDate, metrics?.secureConnectionEndDate),
            eofToRequestEndMs: millisBetween(eofEnqueuedAt, metrics?.requestEndDate),
            requestEndToFirstByteMs: millisBetween(metrics?.requestEndDate, metrics?.responseStartDate),
            responseBodyMs: millisBetween(metrics?.responseStartDate, metrics?.responseEndDate),
            providerWaitMs: providerWaitMs,
            serverRequestMs: roundTenths(decoded.request_time_ms),
            serverSyncMs: roundTenths(decoded.sync_time_ms),
            serverAuthMs: roundTenths(decoded.auth_time_ms),
            cleanupUsed: useCleaned
        )
        print("[Lora Voice] AssemblyAI Dictation (\(path)): response \(Int(providerWaitMs ?? -1))ms after stop, server \(Int(decoded.request_time_ms ?? -1))ms, sync \(Int(decoded.sync_time_ms ?? -1))ms, reused=\(metrics?.isReusedConnection.description ?? "?"), proto=\(metrics?.networkProtocolName ?? "?"), audio \(Int(decoded.audio_duration_ms ?? -1))ms, cleanup \(useCleaned ? "used" : "skipped (\(decoded.llm_error ?? "empty"))")")
        return (useCleaned ? cleaned : verbatim, diagnostics)
    }

    /// Captures `URLSessionTaskTransactionMetrics` for a single request without sharing state across calls.
    private final class TaskMetricsCollector: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        private let lock = NSLock()
        private var storedMetrics: URLSessionTaskTransactionMetrics?

        var transactionMetrics: URLSessionTaskTransactionMetrics? {
            lock.lock()
            defer { lock.unlock() }
            return storedMetrics
        }

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            let networkMetric = metrics.transactionMetrics.last { $0.resourceFetchType == .networkLoad }
                ?? metrics.transactionMetrics.last
            lock.lock()
            storedMetrics = networkMetric
            lock.unlock()
        }
    }

    // MARK: - Streamed request body

    /// One in-flight Dictation request whose body is fed through a bound stream pair while recording.
    /// PCM16 encoding and stream writes happen on a private serial queue off `@MainActor`.
    private final class UploadSession: @unchecked Sendable {
        private let queue = DispatchQueue(label: "LoraVoice.AssemblyAIDictation.upload", qos: .userInteractive)
        private let output: OutputStream
        private let suffix: Data
        let metricsCollector = TaskMetricsCollector()
        let responseTask: Task<(Data, URLResponse), Error>

        // Main-actor-only bookkeeping.
        var sentSamples = 0
        private(set) var unusableReason: String?
        var unusable: Bool { unusableReason != nil }

        // Queue-only state.
        private var writeFailed = false
        private var closed = false

        init(httpSession: URLSession, request: URLRequest, prefix: Data, boundary: String) {
            var input: InputStream?
            var output: OutputStream?
            // 512 KB holds ~16 s of 16 kHz PCM16 while URLSession drains continuously at 32 KB/s,
            // avoiding a 4 MB buffer allocation on every short dictation.
            Stream.getBoundStreams(withBufferSize: 512 * 1024, inputStream: &input, outputStream: &output)
            self.output = output!
            self.suffix = AssemblyAIDictationTranscriber.multipartSuffix(boundary: boundary)
            var streamed = request
            streamed.httpBodyStream = input
            let collector = self.metricsCollector
            let task = Task { try await httpSession.data(for: streamed, delegate: collector) }
            responseTask = task
            let out = self.output
            queue.async { [self] in
                out.open()
                writeAll(prefix)
            }
        }

        func markUnusable(_ reason: String) {
            if unusableReason == nil {
                unusableReason = reason
                print("[Lora Voice] AssemblyAI Dictation live upload: \(reason); will use batch")
            }
        }

        /// Converts Float32 audio to 16-bit PCM and writes it on the upload queue (off `@MainActor`).
        func writeSamples(_ samples: [Float]) {
            guard !samples.isEmpty else { return }
            queue.async { [self] in
                guard !writeFailed, !closed else { return }
                writeAll(WAVEncoder.pcm16LE(samples))
            }
        }

        /// Enqueues the closing boundary and ends the body so the server can respond immediately.
        func finish() {
            queue.async { [self] in
                writeAll(suffix)
                closeOutput()
            }
        }

        func cancel() {
            responseTask.cancel()
            queue.async { [self] in closeOutput() }
        }

        private func closeOutput() {
            guard !closed else { return }
            closed = true
            output.close()
        }

        private func writeAll(_ data: Data) {
            guard !writeFailed, !closed, !data.isEmpty else { return }
            data.withUnsafeBytes { raw in
                guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return }
                var offset = 0
                while offset < data.count {
                    let written = output.write(base + offset, maxLength: data.count - offset)
                    if written <= 0 {
                        writeFailed = true
                        print("[Lora Voice] AssemblyAI Dictation live upload write failed: \(output.streamError?.localizedDescription ?? "stream closed")")
                        return
                    }
                    offset += written
                }
            }
        }
    }
}
