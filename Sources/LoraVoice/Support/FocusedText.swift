import AppKit
import ApplicationServices
import LoraVoiceCore

/// Reads the text just before the cursor in whatever field has keyboard focus, using the
/// Accessibility permission Lora Voice already has for pasting. Used as a hint for transcription
/// (`DictationContext.textBeforeCursor`).
///
/// **Never reads password fields.** A secure text field, by role or subrole, is skipped, and so is
/// an element whose role can't be read (fails closed). Lora Voice's own windows are skipped too.
///
/// Each read is a synchronous round trip into the other app, so call this off the main thread;
/// a short messaging timeout keeps a hung app from stalling it.
enum FocusedText {
    struct Snapshot: Sendable {
        var textBeforeCursor: String?
        /// Terminal prompt context for local spacing and casing only.
        var localPrompt: String?
        /// True when the focused field is a password field (or couldn't be checked). A dictation
        /// into it must not be remembered as context for later ones.
        var isSecure = false
        /// The focused field is a Chromium browser's address bar, which trims a pasted leading
        /// space, so context-aware paste types that space instead (`ClipboardPaster.paste`).
        var isBrowserAddressBar = false
    }

    private static let timeout: Float = 0.15

    static func capture(maxCharacters: Int, checkBrowserAddressBar: Bool = true) -> Snapshot {
        guard AXIsProcessTrusted() else { return Snapshot() }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, timeout)
        // Electron apps often leave the system-wide lookup empty even with accessibility on
        // (`ElectronAccessibility`); asking the focused app directly finds their text field.
        let focusedApp: AXUIElement? = attribute(system, kAXFocusedApplicationAttribute)
        if let focusedApp { AXUIElementSetMessagingTimeout(focusedApp, timeout) }
        guard let focused: AXUIElement = attribute(system, kAXFocusedUIElementAttribute)
            ?? focusedApp.flatMap({ attribute($0, kAXFocusedUIElementAttribute) }) else { return Snapshot() }
        AXUIElementSetMessagingTimeout(focused, timeout)

        var pid: pid_t = 0
        if AXUIElementGetPid(focused, &pid) == .success, pid == ProcessInfo.processInfo.processIdentifier {
            return Snapshot()
        }

        guard let role: String = attribute(focused, kAXRoleAttribute) else { return Snapshot(isSecure: true) }
        let subrole: String? = attribute(focused, kAXSubroleAttribute)
        if role == "AXSecureTextField" || subrole == "AXSecureTextField" {
            return Snapshot(isSecure: true)
        }

        let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        if bundleID == "com.superlogical.rex" {
            let prefix = textBeforeCursor(in: focused, maxCharacters: maxCharacters, requireSelection: true)
            let prompt = prefix.map { TerminalPrompt.rexInput(beforeCursor: $0) }
                ?? (attribute(focused, kAXValueAttribute) as String?).flatMap { TerminalPrompt.rexInput(fromScreen: $0) }
            return Snapshot(localPrompt: prompt)
        }
        if let bundleID, terminalApps.contains(bundleID) {
            let screen: String? = attribute(focused, kAXValueAttribute)
            return Snapshot(textBeforeCursor: screen.flatMap { TerminalPrompt.input(fromScreen: $0) })
        }
        if isXtermInput(focused) {
            return Snapshot(textBeforeCursor: xtermScreen(around: focused).flatMap { TerminalPrompt.input(fromScreen: $0) })
        }
        let text = textBeforeCursor(in: focused, maxCharacters: maxCharacters)
        // Walking up to 25 AX parents is up to 50 IPC round trips; skip it unless Context-Aware
        // paste could actually prepend a space in a Chromium address bar (always an AXTextField).
        let couldNeedTypedSpace = checkBrowserAddressBar
            && role == "AXTextField"
            && bundleID.map(chromiumBrowsers.contains) == true
            && text.flatMap(\.last).map { !$0.isWhitespace } == true
        return Snapshot(
            textBeforeCursor: text,
            isBrowserAddressBar: couldNeedTypedSpace && isOutsideWebPage(focused)
        )
    }

    /// Chromium-based browsers, whose address bar trims a pasted leading space.
    private static let chromiumBrowsers: Set<String> = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.microsoft.edgemac",
        "com.brave.Browser", "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "org.chromium.Chromium",
    ]

    /// A text field in the browser's own toolbar (the address bar), not in a web page: page fields
    /// sit inside an `AXWebArea`. Language-independent, unlike the field's description.
    private static func isOutsideWebPage(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<25 {
            guard let node = current else { return true }
            if (attribute(node, kAXRoleAttribute) as String?) == "AXWebArea" { return false }
            current = attribute(node, kAXParentAttribute)
        }
        return true
    }

    /// Terminals report their whole screen as the value, with the cursor always at 0, so the text
    /// before the cursor is taken from the prompt line instead.
    private static let terminalApps: Set<String> = [
        "com.mitchellh.ghostty", "com.apple.Terminal", "com.googlecode.iterm2", "com.github.wez.wezterm",
        "net.kovidgoyal.kitty", "org.alacritty", "dev.warp.Warp-Stable", "co.zeit.hyper",
    ]

    // MARK: - xterm.js terminals (VS Code, Cursor, and other Electron apps)

    /// An xterm.js terminal's focused element is a hidden, always-empty textarea; the text is drawn
    /// on a canvas. With the app's screen reader mode on (VS Code: Toggle Screen Reader
    /// Accessibility Mode), xterm.js mirrors the visible rows into an `xterm-accessibility-tree`
    /// list next to it, one row per item. Without it there's nothing to read.
    private static func isXtermInput(_ element: AXUIElement) -> Bool {
        let classes: [String] = attribute(element, "AXDOMClassList") ?? []
        return classes.contains("xterm-helper-textarea")
    }

    /// The visible rows of the xterm.js terminal around `input`, joined by newlines, or nil when
    /// the app doesn't expose them (screen reader mode off).
    private static func xtermScreen(around input: AXUIElement) -> String? {
        // Up to the terminal's root (`terminal xterm`), a few levels above the textarea.
        var terminal: AXUIElement? = input
        for _ in 0..<6 {
            guard let current = terminal else { return nil }
            let classes: [String] = attribute(current, "AXDOMClassList") ?? []
            if classes.contains("xterm") { break }
            terminal = attribute(current, kAXParentAttribute)
        }
        guard let terminal else { return nil }
        let sections: [AXUIElement] = attribute(terminal, kAXChildrenAttribute) ?? []
        guard let mirror = sections.first(where: { (attribute($0, "AXDOMClassList") as [String]?)?.contains("xterm-accessibility") == true }),
              let tree = (attribute(mirror, kAXChildrenAttribute) as [AXUIElement]?)?.first else {
            return nil
        }
        // The prompt is near the bottom; the last rows are enough.
        let rows: [AXUIElement] = (attribute(tree, kAXChildrenAttribute) ?? []).suffix(80)
        let lines = rows.map { row -> String in
            let texts: [AXUIElement] = attribute(row, kAXChildrenAttribute) ?? []
            return texts.compactMap { attribute($0, kAXValueAttribute) as String? }.joined()
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    private static func textBeforeCursor(in element: AXUIElement, maxCharacters: Int, requireSelection: Bool = false) -> String? {
        // Where the cursor is: the start of the selection (UTF-16 offsets, like NSString).
        if let rangeValue: AXValue = attribute(element, kAXSelectedTextRangeAttribute) {
            var selection = CFRange()
            if AXValueGetValue(rangeValue, .cfRange, &selection), selection.location > 0 {
                let start = max(0, selection.location - maxCharacters)
                var wanted = CFRange(location: start, length: selection.location - start)
                if let param = AXValueCreate(.cfRange, &wanted) {
                    var result: CFTypeRef?
                    if AXUIElementCopyParameterizedAttributeValue(element, kAXStringForRangeParameterizedAttribute as CFString, param, &result) == .success,
                       let text = result as? String {
                        return text
                    }
                }
                // Some apps don't answer the ranged read; slice the full value instead, if it's small.
                if let value: String = attribute(element, kAXValueAttribute) {
                    let ns = value as NSString
                    guard selection.location <= ns.length, ns.length <= 200_000 else { return nil }
                    return ns.substring(with: NSRange(location: start, length: selection.location - start))
                }
                return nil
            }
            if selection.location == 0 { return nil } // cursor at the very start: nothing before it
        }
        if requireSelection { return nil }
        // No cursor position: only trust a short value (a chat box or single-line field), where the
        // cursor is almost always at the end.
        if let value: String = attribute(element, kAXValueAttribute), (value as NSString).length <= 2000 {
            return String(value.suffix(maxCharacters))
        }
        return nil
    }

    private static func attribute<T>(_ element: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
}
