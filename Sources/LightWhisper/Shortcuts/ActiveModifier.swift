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

struct ActiveModifier: Hashable {
    let key: ModifierKey
    let side: ModifierSide  // always .left or .right
}

