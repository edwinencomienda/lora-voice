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

enum ModifierSide: String, Codable {
    case left
    case right
    case any

    var prefix: String {
        switch self {
        case .left: return "L"
        case .right: return "R"
        case .any: return ""
        }
    }
}

