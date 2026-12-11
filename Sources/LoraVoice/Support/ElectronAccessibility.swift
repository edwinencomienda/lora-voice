import AppKit
import ApplicationServices

/// Electron apps (VS Code, T3 Code, Slack, Discord, Notion…) don't build their accessibility tree
/// unless asked, so macOS reports no focused text field in them and Lora Voice can't read the text
/// before the cursor (nearby text, context-aware paste). Setting `AXManualAccessibility` on the app
/// turns it on, the way screen readers and other dictation apps do. It lasts until the app quits.
///
/// Only Electron apps get it (detected by their bundled Electron Framework), never Chrome or Safari:
/// Chromium's own switch, `AXEnhancedUserInterface`, changes how their windows behave.
@MainActor
enum ElectronAccessibility {
    private static var enabled: Set<pid_t> = []
    private static var observer: NSObjectProtocol?

    /// Turns it on for the frontmost app now and for every Electron app that comes to the front.
    static func start() {
        if let app = NSWorkspace.shared.frontmostApplication { enableIfNeeded(app) }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            MainActor.assumeIsolated { enableIfNeeded(app) }
        }
    }

    static func enableIfNeeded(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard !enabled.contains(pid), AXIsProcessTrusted(), isElectron(app) else { return }
        let element = AXUIElementCreateApplication(pid)
        if AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue) == .success {
            enabled.insert(pid)
            print("[Lora Voice] Accessibility turned on for Electron app \(app.bundleIdentifier ?? "?")")
        }
    }

    private static func isElectron(_ app: NSRunningApplication) -> Bool {
        guard let bundle = app.bundleURL else { return false }
        let framework = bundle.appendingPathComponent("Contents/Frameworks/Electron Framework.framework")
        return FileManager.default.fileExists(atPath: framework.path)
    }
}
