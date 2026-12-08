import AppKit
@preconcurrency import AVFoundation
import ApplicationServices
import Foundation

/// Live view of the two macOS permissions LightWhisper needs, for setup and Settings.
/// Polls while observed because macOS doesn't notify apps when Accessibility is granted.
@MainActor
final class PermissionsMonitor: ObservableObject {
    @Published private(set) var microphone: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @Published private(set) var accessibilityGranted: Bool = AXIsProcessTrusted()

    private var timer: Timer?

    var microphoneGranted: Bool { microphone == .authorized }

    func start() {
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func refresh() {
        let mic = AVCaptureDevice.authorizationStatus(for: .audio)
        if mic != microphone { microphone = mic }
        let ax = AXIsProcessTrusted()
        if ax != accessibilityGranted { accessibilityGranted = ax }
    }

    /// Shows the system prompt the first time; afterwards macOS only allows changing it in
    /// System Settings, so open that pane instead.
    func requestMicrophone() {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined:
            Task { @MainActor in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                self.refresh()
            }
        default:
            Self.openPrivacyPane("Privacy_Microphone")
        }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(options) {
            Self.openPrivacyPane("Privacy_Accessibility")
        }
        refresh()
    }

    static func openPrivacyPane(_ anchor: String) {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") else { return }
        NSWorkspace.shared.open(url)
    }
}
