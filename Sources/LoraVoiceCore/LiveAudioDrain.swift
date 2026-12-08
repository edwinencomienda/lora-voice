import Foundation

/// Bridges a capture thread to a single ordered main-actor consumer. Calling `finish()` is a
/// lossless barrier: every frame accepted before it is processed before the method returns.
public final class LiveAudioDrain {
    private let continuation: AsyncStream<[Float]>.Continuation
    private let consumer: Task<Void, Never>

    @MainActor
    public init(consume: @escaping @MainActor ([Float]) -> Void) {
        let (stream, continuation) = AsyncStream<[Float]>.makeStream()
        self.continuation = continuation
        consumer = Task { @MainActor in
            for await samples in stream {
                consume(samples)
            }
        }
    }

    /// Safe to call from the audio capture thread.
    public func yield(_ samples: [Float]) {
        continuation.yield(samples)
    }

    @MainActor
    public func finish() async {
        continuation.finish()
        await consumer.value
    }

    public func cancel() {
        continuation.finish()
        consumer.cancel()
    }
}
