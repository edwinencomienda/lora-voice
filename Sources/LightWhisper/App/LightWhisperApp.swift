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

final class SingleInstanceLock {
    private let fileDescriptor: Int32

    private init(fileDescriptor: Int32) {
        self.fileDescriptor = fileDescriptor
    }

    deinit {
        flock(fileDescriptor, LOCK_UN)
        close(fileDescriptor)
    }

    static func acquire() -> SingleInstanceLock? {
        let lockURL = FileManager.default.temporaryDirectory.appendingPathComponent("LightWhisper.lock")
        let fileDescriptor = open(lockURL.path, O_CREAT | O_RDWR, S_IRUSR | S_IWUSR)
        guard fileDescriptor >= 0 else {
            return nil
        }

        guard flock(fileDescriptor, LOCK_EX | LOCK_NB) == 0 else {
            close(fileDescriptor)
            return nil
        }

        return SingleInstanceLock(fileDescriptor: fileDescriptor)
    }
}

@main
final class LightWhisperApp {
    private static var delegate: AppDelegate?
    private static var instanceLock: SingleInstanceLock?

    @MainActor
    static func main() {
        // Unbuffer stdout so `print` diagnostics flush immediately instead of sitting in a block
        // buffer that's lost when the process is killed (e.g. during `make dev` relaunches).
        setvbuf(stdout, nil, _IONBF, 0)

        guard let lock = SingleInstanceLock.acquire() else {
            print("[LightWhisper] Another LightWhisper instance is already running.")
            return
        }

        let app = NSApplication.shared
        let delegate = AppDelegate()
        self.instanceLock = lock
        self.delegate = delegate

        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
