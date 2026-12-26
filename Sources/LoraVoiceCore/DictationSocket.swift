import Foundation

/// A turn is revised in place as the speaker continues. Keep drafts separate from results.
public struct DictationEvents {
    public enum Action: Equatable { case none, began, caption(String), result, failed }
    private var turns: [Int: String] = [:]
    private var previewAvailable = true
    public init() {}

    private struct Event: Decodable {
        let type: String
        let turn_order: Int?
        let transcript: String?
        let fatal: Bool?
    }

    public mutating func receive(_ data: Data) throws -> Action {
        let event = try JSONDecoder().decode(Event.self, from: data)
        switch event.type {
        case "session.begin": return .began
        case "session.turn":
            guard previewAvailable, let index = event.turn_order, let text = event.transcript else { return .none }
            turns[index] = text
            // Only a couple of lines are visible. Bound the draft even on long sessions.
            let recent = turns.keys.sorted().suffix(8)
            turns = turns.filter { recent.contains($0.key) }
            return .caption(recent.compactMap { turns[$0] }.filter { !$0.isEmpty }.joined(separator: " "))
        case "session.warning":
            previewAvailable = false
            turns.removeAll()
            return .caption("")
        case "session.result": return .result
        case "session.termination": return .failed // closed before a result
        case "session.error": return event.fatal == false ? .none : .failed
        default: return .none
        }
    }
}

/// One ordered sender and a concurrent receiver per recording. A broken socket leaves
/// the recorder's original samples intact for the HTTP fallback.
@MainActor
public final class DictationSocket {
    private let socket: URLSessionWebSocketTask
    private let queue: AsyncStream<URLSessionWebSocketTask.Message>.Continuation
    private var sender: Task<Void, Never>?
    private var receiver: Task<Data, Error>?
    private var pending = Data()
    private var finished = false
    private var began = false
    private var pendingUpdate: String?

    /// Only send session.update after the opening acknowledgement.
    public func updateHints(_ json: String) {
        guard !finished else { return }
        if began { enqueue(.string(json)) } else { pendingUpdate = json }
    }

    public init(socket: URLSessionWebSocketTask, config: Data, caption: @escaping (String) -> Void) {
        self.socket = socket
        let (messages, continuation) = AsyncStream<URLSessionWebSocketTask.Message>.makeStream(
            bufferingPolicy: .bufferingOldest(200))
        queue = continuation
        socket.resume()
        sender = Task {
            do {
                try await socket.send(.string(String(decoding: config, as: UTF8.self)))
                for await message in messages {
                    try await socket.send(message)
                }
            } catch {
                socket.cancel()
            }
        }
        receiver = Task { [weak self] in
            defer {
                continuation.finish()
                socket.cancel(with: .normalClosure, reason: nil)
                if self?.finished == false { caption("") }
            }
            var events = DictationEvents()
            while true {
                let data: Data
                switch try await socket.receive() {
                case .string(let text): data = Data(text.utf8)
                case .data(let bytes): data = bytes
                @unknown default: throw URLError(.cannotParseResponse)
                }
                switch try events.receive(data) {
                case .none: break
                case .began:
                    self?.began = true
                    if let update = self?.pendingUpdate {
                        self?.pendingUpdate = nil
                        self?.updateHints(update)
                    }
                case .caption(let text): if self?.finished == false { caption(text) }
                case .result:
                    guard self?.finished == true else { throw URLError(.badServerResponse) }
                    return data
                case .failed: throw URLError(.badServerResponse)
                }
            }
        }
    }

    private func enqueue(_ message: URLSessionWebSocketTask.Message) {
        if case .dropped = queue.yield(message) { socket.cancel() }
    }

    public func append(_ samples: [Float]) {
        guard !finished else { return }
        pending.append(samples.withUnsafeBytes { PCM16.encode($0) })
        // 50 ms of 16 kHz mono PCM16.
        while pending.count >= 1600 {
            enqueue(.data(pending.prefix(1600)))
            pending.removeFirst(1600)
        }
    }

    public func finish() async throws -> Data {
        guard !finished, let receiver else { throw URLError(.cancelled) }
        finished = true
        if !pending.isEmpty { enqueue(.data(pending)) }
        enqueue(.string(#"{"type":"session.terminate"}"#))
        queue.finish()
        let timeout = Task { [socket] in
            try await Task.sleep(for: .seconds(90))
            socket.cancel()
        }
        defer { timeout.cancel() }
        return try await withTaskCancellationHandler {
            try await receiver.value
        } onCancel: { [socket] in socket.cancel() }
    }

    public func cancel() {
        finished = true
        queue.finish()
        sender?.cancel()
        receiver?.cancel()
        socket.cancel(with: .goingAway, reason: nil)
    }
}
