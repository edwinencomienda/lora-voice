/// A capped FIFO that advances a logical start index and compacts occasionally. This avoids an
/// O(buffer-size) `Array.removeFirst` on every microphone callback after the cap is reached.
public struct CappedSampleBuffer {
    private var storage: [Float] = []
    private var startIndex = 0

    public init() {}

    public var values: [Float] {
        guard startIndex < storage.count else { return [] }
        return Array(storage[startIndex...])
    }

    public mutating func append(_ samples: [Float], maximumCount: Int) {
        samples.withUnsafeBufferPointer { buffer in
            append(buffer, maximumCount: maximumCount)
        }
    }

    public mutating func append(_ samples: UnsafeBufferPointer<Float>, maximumCount: Int) {
        guard maximumCount > 0 else {
            reset()
            return
        }
        guard !samples.isEmpty else { return }
        storage.append(contentsOf: samples)
        startIndex = max(startIndex, storage.count - maximumCount)

        // Compact in large batches instead of copying almost the entire buffer every callback.
        if startIndex >= maximumCount {
            storage.removeFirst(startIndex)
            startIndex = 0
        }
    }

    public mutating func reset() {
        storage.removeAll(keepingCapacity: true)
        startIndex = 0
    }
}
