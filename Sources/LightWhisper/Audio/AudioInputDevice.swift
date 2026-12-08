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

struct AudioInputDevice: Equatable {
    let id: AudioDeviceID
    let uid: String
    let name: String
    let isBluetooth: Bool

    init(id: AudioDeviceID, uid: String, name: String, isBluetooth: Bool = false) {
        self.id = id
        self.uid = uid
        self.name = name
        self.isBluetooth = isBluetooth
    }
}

