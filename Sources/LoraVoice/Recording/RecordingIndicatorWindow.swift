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

@MainActor
final class RecordingIndicatorWindow: NSObject, NSWindowDelegate {
    private let window: NSPanel
    private let caption = LiveCaptionPanel()

    private var pillFrame: NSRect {
        NSRect(x: window.frame.midX - pillSize.width / 2,
               y: window.frame.maxY - RecordingIndicatorView.shadowMargin - pillSize.height,
               width: pillSize.width, height: pillSize.height)
    }

    func showCaption(_ text: String) {
        guard let screen = window.screen ?? NSScreen.main else { return }
        caption.display(text, above: pillFrame, on: screen)
    }

    private let contentView: DraggableHostingView<RecordingIndicatorView>
    private let settings = AppSettings.shared
    private let status: RecordingStatus
    private var appActivationObserver: NSObjectProtocol?
    private var mouseEventMonitor: Any?
    private var isAnimatingEntrance = false
    private var isDraggingWindow = false
    /// The pill's current size inside the fixed canvas, reported by the view. Used so only a
    /// press on the pill itself (not the transparent margin around it) starts a drag or click.
    private var pillSize = RecordingIndicatorView.baseSize
    private var animationGeneration = 0
    /// Window origin at mouse-down, to tell a click (no move → toggle recording) from a drag (move).
    private var dragStartOrigin: NSPoint?
    private var dragStartMouseLocation: NSPoint?
    /// Called when the always-on idle pill's mic is clicked, to start recording.
    var onMicTap: (() -> Void)?

    init(status: RecordingStatus) {
        self.status = status
        // The window is a fixed, transparent canvas. The pill is drawn and animated inside it by
        // SwiftUI, so growing and shrinking never resizes the window. Resizing the window frame by
        // frame let its corner mask and shadow fall a frame behind the blurred background, which
        // showed as a sharp-cornered rectangle mid-animation.
        let initialSize = RecordingIndicatorView.canvasSize
        contentView = DraggableHostingView(rootView: RecordingIndicatorView(status: status))
        window = NSPanel(
            contentRect: NSRect(
                origin: .zero,
                size: initialSize
            ),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init()
        contentView.rootView = RecordingIndicatorView(
            status: status,
            onSizeChange: { [weak self] size in self?.pillSize = size }
        )
        // The app can force its own appearance. Keep the floating panel tied
        // to macOS independently, including when Auto changes at sunset.
        syncSystemAppearance()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(systemAppearanceChanged(_:)),
            name: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil
        )
        window.contentView = contentView
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Only the panel background draws a shadow, never the transparent canvas.
        window.hasShadow = false
        updateDragBehavior()
        window.delegate = self
    }

    @objc private func systemAppearanceChanged(_ notification: Notification) {
        syncSystemAppearance()
    }

    private func syncSystemAppearance() {
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        caption.appearance = window.appearance
    }

    func show() {
        syncSystemAppearance()
        updateDragBehavior()
        // Always-on mode: the pill is already on screen, so just expand in place — the phase change
        // drives the resize. Skip the entrance bounce and re-positioning.
        if settings.alwaysShowMiniRecorder, window.isVisible {
            observeAppSwitches()
            observeMouseEvents()
            return
        }
        position()
        playEntranceAnimation()
        observeAppSwitches()
        observeMouseEvents()
    }

    /// Show the small idle mic pill and keep it on screen (always-on mode). Called at launch and
    /// when the setting is turned on.
    func showAlwaysOnPill() {
        guard settings.alwaysShowMiniRecorder else { return }
        syncSystemAppearance()
        status.endRecordingRun()  // ensure idle phase → the view renders the pill
        updateDragBehavior()
        position()
        window.alphaValue = 1
        window.orderFrontRegardless()
        observeAppSwitches()
        observeMouseEvents()
    }

    /// Turn always-on mode on/off at runtime: show the pill, or hide the window if it's idle.
    func setAlwaysOn(_ on: Bool) {
        if on {
            showAlwaysOnPill()
        } else if status.phase == .idle {
            window.orderOut(nil)
        }
    }

    func hide() {
        showCaption("")
        // Always-on mode: don't fade the window out — collapse back to the idle pill and keep it
        // visible. Setting the phase to idle makes the view animate the pill back down.
        if settings.alwaysShowMiniRecorder {
            status.endRecordingRun()
            updateDragBehavior()
            return
        }
        if let appActivationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(appActivationObserver)
            self.appActivationObserver = nil
        }
        if let mouseEventMonitor {
            NSEvent.removeMonitor(mouseEventMonitor)
            self.mouseEventMonitor = nil
        }
        // Keep the current phase (e.g. the transcribing spinner) on screen while the window
        // fades out, then reset once it's actually gone — so the spinner and text disappear
        // together with the window instead of the left side blanking mid-fade when a fast
        // transcription flips the phase to idle early.
        playExitAnimation()
    }

    /// Keep the indicator's app icon/name in sync with the frontmost app while it's shown,
    /// so it reflects wherever the transcript will actually be pasted.
    private func observeAppSwitches() {
        guard appActivationObserver == nil else { return }
        appActivationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.bundleIdentifier != Bundle.main.bundleIdentifier
            else { return }
            MainActor.assumeIsolated {
                self?.status.targetAppName = app.localizedName ?? ""
                self?.status.targetAppBundleID = app.bundleIdentifier ?? ""
            }
        }
    }

    private func observeMouseEvents() {
        guard mouseEventMonitor == nil else { return }
        mouseEventMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            guard let self else { return event }
            MainActor.assumeIsolated {
                switch event.type {
                case .leftMouseDown where event.window === self.window && self.pillContains(event.locationInWindow):
                    self.dragStartOrigin = self.window.frame.origin
                    self.dragStartMouseLocation = NSEvent.mouseLocation
                    self.setDraggingWindow(true)
                case .leftMouseDragged where self.isDraggingWindow:
                    if let origin = self.dragStartOrigin, let start = self.dragStartMouseLocation {
                        let current = NSEvent.mouseLocation
                        self.window.setFrameOrigin(NSPoint(x: origin.x + current.x - start.x,
                                                           y: origin.y + current.y - start.y))
                    }
                case .leftMouseUp where self.isDraggingWindow:
                    let start = self.dragStartOrigin
                    self.dragStartOrigin = nil
                    self.dragStartMouseLocation = nil
                    let moved = start.map { abs($0.x - self.window.frame.origin.x) > 2 || abs($0.y - self.window.frame.origin.y) > 2 } ?? false
                    self.setDraggingWindow(false)
                    // Always-on mode: a click (mouse-up with no drag) on the pill/indicator toggles
                    // recording; a drag just repositions it.
                    if !moved, self.settings.alwaysShowMiniRecorder {
                        self.onMicTap?()
                    }
                default:
                    break
                }
            }
            return event
        }
    }

    func windowDidMove(_ notification: Notification) {
        guard notification.object as? NSWindow == window else {
            return
        }
        if caption.isVisible, let screen = window.screen {
            caption.position(above: pillFrame, on: screen)
        }
        guard !isAnimatingEntrance else {
            return
        }

        if isDraggingWindow {
            return
        }

        settings.recordingIndicatorOrigin = window.frame.origin
    }

    private func setDraggingWindow(_ isDragging: Bool) {
        guard isDraggingWindow != isDragging else { return }
        isDraggingWindow = isDragging

        if !isDragging {
            settings.recordingIndicatorOrigin = window.frame.origin
        }
    }

    /// The pill's rect in window coordinates (bottom-left origin): horizontally centered and
    /// `shadowMargin` below the canvas top, growing downward.
    private func pillContains(_ point: NSPoint) -> Bool {
        let canvas = RecordingIndicatorView.canvasSize
        let margin = RecordingIndicatorView.shadowMargin
        let rect = NSRect(
            x: (canvas.width - pillSize.width) / 2,
            y: canvas.height - margin - pillSize.height,
            width: pillSize.width,
            height: pillSize.height
        )
        return rect.contains(point)
    }

    /// Moves the canvas so the pill's top edge is centered on `point` (screen coordinates).
    private func setPillTopCenter(_ point: NSPoint) {
        let canvas = RecordingIndicatorView.canvasSize
        window.setFrameOrigin(NSPoint(
            x: point.x - canvas.width / 2,
            y: point.y + RecordingIndicatorView.shadowMargin - canvas.height
        ))
    }

    private func playEntranceAnimation() {
        animationGeneration += 1
        isAnimatingEntrance = false
        window.alphaValue = 1
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
    }

    private func playExitAnimation() {
        animationGeneration += 1
        let generation = animationGeneration
        let restingFrame = window.frame
        let overshootFrame = restingFrame.offsetBy(dx: 0, dy: 5)
        let endFrame = restingFrame.offsetBy(dx: 0, dy: -18)

        isAnimatingEntrance = true
        window.alphaValue = 1
        window.setFrame(restingFrame, display: true)

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.08
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            window.animator().setFrame(overshootFrame, display: true)
        } completionHandler: {
            Task { @MainActor in
                guard self.animationGeneration == generation else { return }
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.1
                    context.timingFunction = CAMediaTimingFunction(name: .easeIn)
                    self.window.animator().alphaValue = 0
                    self.window.animator().setFrame(endFrame, display: true)
                } completionHandler: {
                    Task { @MainActor in
                        guard self.animationGeneration == generation else { return }
                        self.window.orderOut(nil)
                        self.window.alphaValue = 1
                        self.window.setFrame(restingFrame, display: true)
                        self.isAnimatingEntrance = false
                        // Now that the window is off screen, reset the recording state.
                        self.status.endRecordingRun()
                    }
                }
            }
        }
    }

    private func position() {
        updateDragBehavior()

        // Follow-cursor mode wins over the saved/default position: each show, place the panel
        // just above the pointer.
        if settings.recordingIndicatorFollowsCursor, positionNearCursor() {
            return
        }

        if let savedOrigin = settings.recordingIndicatorOrigin {
            window.setFrameOrigin(savedOrigin)
            return
        }

        guard let screen = NSScreen.main else {
            return
        }

        // Default (no saved position, follow-cursor off): the pill sits dead center of the main screen.
        let frame = screen.visibleFrame
        setPillTopCenter(NSPoint(x: frame.midX, y: frame.midY + RecordingIndicatorView.compactHeight / 2))
    }

    private func updateDragBehavior() {
        // Movement is handled by the mouse monitor so click detection and dragging
        // see the same gesture, including when another app is active.
        contentView.allowsWindowDragging = false
        window.isMovableByWindowBackground = false
    }

    /// Position the panel centered horizontally on the mouse and `gap` points above it, then —
    /// like a dropdown — flip below when there's no room above and clamp to the cursor's screen
    /// so it's never pushed off any edge. Returns false if the cursor's screen can't be found.
    @discardableResult
    private func positionNearCursor() -> Bool {
        let mouse = NSEvent.mouseLocation  // screen coords, bottom-left origin
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main else {
            return false
        }

        let visible = screen.visibleFrame
        // Place the pill as it first appears: one line tall, and allow for its widest size so
        // it never grows off the screen edge.
        let height = RecordingIndicatorView.compactHeight
        let maxWidth = RecordingIndicatorView.baseSize.width
        let gap: CGFloat = 50
        // Keep this much clearance from the left/right screen edges instead of sitting flush.
        let edgeMargin: CGFloat = 25

        // Preferred: above the cursor (bottom edge `gap` above it), centered horizontally.
        var top = mouse.y + gap + height

        // Not enough room above → flip below the cursor. If neither fully fits, clamp on screen.
        if top > visible.maxY {
            let below = mouse.y - gap
            top = below - height >= visible.minY ? below : min(max(top, visible.minY + height), visible.maxY)
        }

        // Keep within the screen horizontally, leaving a gap from each edge.
        let centerX = min(
            max(mouse.x, visible.minX + edgeMargin + maxWidth / 2),
            visible.maxX - edgeMargin - maxWidth / 2
        )

        setPillTopCenter(NSPoint(x: centerX, y: top))
        return true
    }
}
