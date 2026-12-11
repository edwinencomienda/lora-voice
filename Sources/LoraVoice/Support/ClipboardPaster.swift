import AppKit
import Carbon

/// Pastes text into the frontmost app via Cmd+V, then restores the user's
/// original clipboard once the paste has been consumed.
///
/// macOS gives no callback for "the target app finished reading the pasteboard,"
/// so restoring the original clipboard is fundamentally a timing problem. Rather
/// than hand-tune a single delay (which trades one failure for another — restore
/// too early and the target pastes the *old* clipboard; too late and the
/// transcript lingers), we combine two rules:
///
///   1. Keep the transcript on the pasteboard for a generous grace period so even
///      slow targets (Electron / web apps) have time to read it.
///   2. Track the pasteboard's `changeCount`. We only restore the original
///      clipboard if the board still holds exactly what we put there. If anything
///      else wrote to the clipboard during the grace period, the count moves and
///      we abandon the restore instead of clobbering the new contents.
///
/// `changeCount` is the canonical "did the clipboard change" signal — far more
/// reliable than comparing string contents, which breaks on rich data or when the
/// transcript happens to equal the prior clipboard. Because the guard makes a long
/// delay safe, we can afford to be generous and stop chasing the race.
@MainActor
final class ClipboardPaster {
    private let pasteboard: NSPasteboard
    private let restoreDelay: TimeInterval

    private var pendingRestore: DispatchWorkItem?
    private var originalClipboard: PasteboardSnapshot?
    /// The `changeCount` we expect to see while *our* transcript is on the board.
    private var ownedChangeCount: Int?
    /// Snapshot pre-captured off the main thread while transcription is in flight so `paste`
    /// doesn't stall reading large/promised clipboard items right before posting Cmd+V.
    private var preparedSnapshot: (changeCount: Int, snapshot: PasteboardSnapshot)?
    private var pendingCaptureTask: Task<Void, Never>?
    private var pendingCaptureChangeCount: Int?
    /// True when the most recent `paste(_:)` reused a pre-captured (or already-owned) snapshot.
    private(set) var lastPasteUsedPreparedSnapshot = false

    init(pasteboard: NSPasteboard = .general, restoreDelay: TimeInterval = 0.6) {
        self.pasteboard = pasteboard
        self.restoreDelay = restoreDelay
    }

    /// Starts snapshotting the current clipboard off `@MainActor` (e.g. when stop is requested)
    /// so it completes during the network round trip instead of blocking `paste(_:)`.
    func prepareSnapshot() {
        let currentCount = pasteboard.changeCount
        if ownedChangeCount == currentCount && originalClipboard != nil {
            return
        }
        if preparedSnapshot?.changeCount == currentCount {
            return
        }
        if pendingCaptureTask != nil, pendingCaptureChangeCount == currentCount {
            return
        }

        pendingCaptureTask?.cancel()
        pendingCaptureChangeCount = currentCount
        let board = pasteboard
        pendingCaptureTask = Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .userInitiated) {
                PasteboardSnapshot.capture(from: board)
            }.value
            guard let self, !Task.isCancelled else { return }
            self.pendingCaptureTask = nil
            self.pendingCaptureChangeCount = nil
            if self.pasteboard.changeCount == currentCount {
                self.preparedSnapshot = (currentCount, snapshot)
            }
        }
    }

    /// If a pre-capture for the current clipboard is still running, waits for it to finish so
    /// `paste(_:)` doesn't duplicate work or clear the board mid-capture. Returns immediately
    /// (zero suspension) in the common case where capture already finished during transcription.
    func awaitPreparedSnapshotIfNeeded() async {
        let currentCount = pasteboard.changeCount
        if ownedChangeCount == currentCount && originalClipboard != nil {
            return
        }
        if preparedSnapshot?.changeCount == currentCount {
            return
        }
        if let task = pendingCaptureTask, pendingCaptureChangeCount == currentCount {
            await task.value
        }
    }

    /// Writes `text` to the clipboard, sends Cmd+V, and schedules restoration of
    /// the user's original clipboard. Returns `false` if the pasteboard write
    /// fails (callers should treat that as "nothing was pasted").
    ///
    /// A leading space (context-aware paste) is pasted with the text, unless `typeLeadingSpace`:
    /// then it's typed as a real keypress first. Only for a Chromium browser's address bar, which
    /// trims leading spaces from pasted text ("best pizza in" + " Paris" became "best pizza
    /// inParis"). Typing it everywhere made keyboard-sound apps click twice.
    @discardableResult
    func paste(_ text: String, typeLeadingSpace: Bool = false) -> Bool {
        guard !text.isEmpty else { return false }
        let typeLeadingSpace = typeLeadingSpace && text.hasPrefix(" ") && text.count > 1
        let text = typeLeadingSpace ? String(text.dropFirst()) : text

        let original = originalSnapshotForNewPaste()

        pasteboard.clearContents()
        guard pasteboard.setString(text, forType: .string) else {
            original.restore(to: pasteboard)
            reset()
            return false
        }

        originalClipboard = original
        // Read *after* our writes so the count reflects the final state the target
        // will read. A plain Cmd+V is a read, not a write, so this value stays put
        // until someone else copies — which is exactly what we want to detect.
        ownedChangeCount = pasteboard.changeCount

        if typeLeadingSpace { Self.sendSpace() }
        Self.sendPasteShortcut()
        scheduleRestore()
        return true
    }

    /// The snapshot to restore after this paste. During a rapid second paste —
    /// restore still pending and our transcript still on the board — we reuse the
    /// snapshot from the first paste so we keep restoring the user's *original*
    /// clipboard, never an intermediate transcript.
    private func originalSnapshotForNewPaste() -> PasteboardSnapshot {
        let currentCount = pasteboard.changeCount
        let previous = originalClipboard
        let boardStillOurs = ownedChangeCount == currentCount

        pendingRestore?.cancel()
        pendingRestore = nil
        pendingCaptureTask?.cancel()
        pendingCaptureTask = nil
        pendingCaptureChangeCount = nil

        if let previous, boardStillOurs {
            preparedSnapshot = nil
            lastPasteUsedPreparedSnapshot = true
            return previous
        }
        if let prepared = preparedSnapshot, prepared.changeCount == currentCount {
            preparedSnapshot = nil
            lastPasteUsedPreparedSnapshot = true
            return prepared.snapshot
        }
        preparedSnapshot = nil
        lastPasteUsedPreparedSnapshot = false
        return PasteboardSnapshot.capture(from: pasteboard)
    }

    private func scheduleRestore() {
        let work = DispatchWorkItem { [weak self] in
            self?.restoreOriginalIfUntouched()
        }
        pendingRestore = work
        DispatchQueue.main.asyncAfter(deadline: .now() + restoreDelay, execute: work)
    }

    private func restoreOriginalIfUntouched() {
        defer { reset() }
        // Only restore if the board still holds exactly our transcript. If the
        // changeCount moved, something else copied — leave it alone.
        guard pasteboard.changeCount == ownedChangeCount else { return }
        originalClipboard?.restore(to: pasteboard)
    }

    private func reset() {
        pendingRestore = nil
        originalClipboard = nil
        ownedChangeCount = nil
    }

    private static func sendSpace() {
        let source = CGEventSource(stateID: .combinedSessionState)
        CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Space), keyDown: true)?.post(tap: .cghidEventTap)
        CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_Space), keyDown: false)?.post(tap: .cghidEventTap)
    }

    private static func sendPasteShortcut() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let keyDown = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true)
        let keyUp = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false)

        keyDown?.flags = .maskCommand
        keyUp?.flags = .maskCommand
        keyDown?.post(tap: .cghidEventTap)
        keyUp?.post(tap: .cghidEventTap)
    }
}
