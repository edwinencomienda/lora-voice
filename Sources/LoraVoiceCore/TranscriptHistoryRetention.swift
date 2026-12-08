import Foundation

public enum TranscriptHistoryRetention {
    public static let transcriptLimit = 100
    public static let recordingLimit = 10

    public static func retainNewest<T>(_ entries: [T]) -> [T] {
        Array(entries.prefix(transcriptLimit))
    }
}
