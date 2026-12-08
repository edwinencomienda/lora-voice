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

enum EncryptedKeyStore {
    // Historical value; changing it would make every saved key unreadable.
    private static let salt = "com.lightwhisper.groq.v1"
    private static let cacheLock = NSLock()
    /// In-memory cache of decrypted keys so hot paths (like recording start) don't repeat
    /// IOKit hardware-UUID lookups, disk reads, and AES-GCM decryption on every dictation.
    private static var valueCache: [String: String?] = [:]
    private static let symmetricKey: SymmetricKey = {
        let material = Data((hardwareUUID() + salt).utf8)
        return SymmetricKey(data: SHA256.hash(data: material))
    }()

    static func get(account: String) -> String? {
        cacheLock.lock()
        if let cached = valueCache[account] {
            cacheLock.unlock()
            return cached
        }
        cacheLock.unlock()

        let loaded: String? = {
            guard let url = try? fileURL(for: account),
                  let blob = try? Data(contentsOf: url),
                  let box = try? AES.GCM.SealedBox(combined: blob),
                  let data = try? AES.GCM.open(box, using: symmetricKey),
                  let value = String(data: data, encoding: .utf8) else {
                return nil
            }
            return value
        }()

        cacheLock.lock()
        valueCache[account] = loaded
        cacheLock.unlock()
        return loaded
    }

    static func set(_ value: String, account: String) {
        guard let url = try? fileURL(for: account) else {
            return
        }

        guard !value.isEmpty else {
            try? FileManager.default.removeItem(at: url)
            cacheLock.lock()
            valueCache[account] = .some(nil)
            cacheLock.unlock()
            return
        }

        guard let box = try? AES.GCM.seal(Data(value.utf8), using: symmetricKey),
              let blob = box.combined else {
            return
        }

        try? blob.write(to: url, options: [.atomic, .completeFileProtection])
        cacheLock.lock()
        valueCache[account] = value
        cacheLock.unlock()
    }

    static func delete(account: String) {
        if let url = try? fileURL(for: account) {
            try? FileManager.default.removeItem(at: url)
        }
        cacheLock.lock()
        valueCache[account] = .some(nil)
        cacheLock.unlock()
    }

    private static func fileURL(for account: String) throws -> URL {
        try FileLocations.applicationSupportDirectory()
            .appendingPathComponent("\(account).enc", isDirectory: false)
    }

    /// The Mac's stable hardware UUID. Falls back to a constant if unavailable so the
    /// store still works (just not machine-bound).
    private static func hardwareUUID() -> String {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPlatformExpertDevice"))
        defer { IOObjectRelease(service) }

        guard service != 0,
              let cf = IORegistryEntryCreateCFProperty(service, "IOPlatformUUID" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
              let uuid = cf as? String else {
            // Historical value, like `salt`: keep it so saved keys stay readable.
            return "lightwhisper-fallback-uuid"
        }

        return uuid
    }
}

