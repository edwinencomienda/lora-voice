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

enum FileLocations {
    static let directoryName = "Lora Voice"
    /// The folder name from before the app was renamed. Its contents (the encrypted API key
    /// and recordings) are moved to `directoryName` the first time the app needs the folder.
    static let legacyDirectoryName = "LightWhisper"

    static func applicationSupportDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let url = base.appendingPathComponent(directoryName, isDirectory: true)
        _ = legacyMigration
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Runs once per launch: moves the pre-rename folder into place if the new one doesn't
    /// exist yet. A move (not a copy) keeps the API key file's protection and avoids duplicates.
    private static let legacyMigration: Void = {
        let fileManager = FileManager.default
        guard let base = try? fileManager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true) else { return }
        let current = base.appendingPathComponent(directoryName, isDirectory: true)
        let legacy = base.appendingPathComponent(legacyDirectoryName, isDirectory: true)
        guard !fileManager.fileExists(atPath: current.path), fileManager.fileExists(atPath: legacy.path) else { return }
        do {
            try fileManager.moveItem(at: legacy, to: current)
        } catch {
            NSLog("[Lora Voice] Couldn't move the old \(legacyDirectoryName) folder: \(error.localizedDescription)")
        }
    }()

    /// History saved before the rename stores recording paths inside the old folder. Maps such
    /// a path to the same file in the current folder when the original path no longer exists.
    static func currentPath(forStoredRecordingPath path: String) -> String {
        guard !path.isEmpty, !FileManager.default.fileExists(atPath: path),
              let current = try? applicationSupportDirectory() else { return path }
        let legacyPrefix = current.deletingLastPathComponent().appendingPathComponent(legacyDirectoryName, isDirectory: true).path + "/"
        guard path.hasPrefix(legacyPrefix) else { return path }
        return current.path + "/" + path.dropFirst(legacyPrefix.count)
    }

    static func recordingsDirectory() throws -> URL {
        let url = try applicationSupportDirectory().appendingPathComponent("Recordings", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func pruneRecordings(keeping limit: Int) throws {
        let directory = try recordingsDirectory()
        let recordings = try FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )
        .filter { $0.pathExtension.localizedCaseInsensitiveCompare("wav") == .orderedSame }
        .sorted { left, right in
            let leftDate = (try? left.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rightDate = (try? right.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return leftDate > rightDate
        }

        for recording in recordings.dropFirst(limit) {
            try FileManager.default.removeItem(at: recording)
        }
    }
}

