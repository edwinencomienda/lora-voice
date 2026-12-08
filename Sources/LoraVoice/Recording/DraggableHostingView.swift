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

final class DraggableHostingView<Content: View>: NSHostingView<Content> {
    var allowsWindowDragging = true

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var mouseDownCanMoveWindow: Bool {
        allowsWindowDragging
    }
}
