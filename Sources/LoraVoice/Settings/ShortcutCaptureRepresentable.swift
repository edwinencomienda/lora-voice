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

struct ShortcutCaptureRepresentable: NSViewRepresentable {
    let onCapture: (KeyboardShortcut) -> Void

    func makeNSView(context: Context) -> ShortcutCaptureView {
        let view = ShortcutCaptureView(onCapture: onCapture)
        DispatchQueue.main.async {
            view.window?.makeFirstResponder(view)
        }
        return view
    }

    func updateNSView(_ nsView: ShortcutCaptureView, context: Context) {}
}

struct ShortcutCaptureField: View {
    @Environment(\.controlActiveState) private var activeState
    @Binding var pending: KeyboardShortcut?
    let onCancel: () -> Void

    var body: some View {
        ShortcutCaptureRepresentable { pending = $0 }
            .onChange(of: activeState) { _, state in
                if state != .key { onCancel() }
            }
            .overlay {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    if let pending {
                        KeyCapsView(shortcut: pending.description)
                    } else {
                        Text("Press the new shortcut…")
                            .foregroundStyle(.secondary)
                    }
                }
                .allowsHitTesting(false)
            }
    }
}
