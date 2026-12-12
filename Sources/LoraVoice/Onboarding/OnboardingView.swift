import AppKit
import LoraVoiceCore
import SwiftUI

/// First-run setup: everything Lora Voice needs on one screen, in order. Each step ticks off
/// live as it's satisfied (permissions are polled), so the user never has to guess what's left.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    let onShortcutChanged: () -> Void
    let onShortcutCapturingChanged: (Bool) -> Void
    let onFinish: () -> Void

    @StateObject private var permissions = PermissionsMonitor()
    @State private var keyDraft: String
    @State private var keyCheck: APIKeyCheckState = .idle

    @ObservedObject private var shortcutStore = ShortcutStore.shared
    @State private var confirmedShortcut: KeyboardShortcut?
    @State private var capturing = false
    @State private var pendingShortcut: KeyboardShortcut?

    private var shortcut: KeyboardShortcut { shortcutStore.activeShortcuts.first ?? .defaultShortcut }
    private var shortcutDone: Bool { !capturing && confirmedShortcut == shortcut }

    init(
        settings: AppSettings,
        onShortcutChanged: @escaping () -> Void,
        onShortcutCapturingChanged: @escaping (Bool) -> Void,
        onFinish: @escaping () -> Void
    ) {
        self.settings = settings
        self.onShortcutChanged = onShortcutChanged
        self.onShortcutCapturingChanged = onShortcutCapturingChanged
        if settings.hasCompletedOnboarding {
            _confirmedShortcut = State(initialValue: ShortcutStore.shared.activeShortcuts.first)
        }
        self.onFinish = onFinish
        _keyDraft = State(initialValue: settings.assemblyAIApiKey)
    }

    private var keyDone: Bool { settings.hasAssemblyAIApiKey && keyCheck != .invalid }
    private var allDone: Bool { shortcutDone && keyDone && permissions.microphoneGranted && permissions.accessibilityGranted }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 28)
                .padding(.bottom, 16)

            ScrollView {
                VStack(spacing: 10) {
                    apiKeyStep
                    permissionStep(
                        number: 2,
                        title: "Allow microphone access",
                        detail: "Used only while you're recording.",
                        done: permissions.microphoneGranted,
                        buttonTitle: permissions.microphone == .notDetermined ? "Allow" : "Open Settings",
                        action: permissions.requestMicrophone
                    )
                    permissionStep(
                        number: 3,
                        title: "Allow Accessibility",
                        detail: "Lets your shortcut work in every app and paste the text where your cursor is.",
                        done: permissions.accessibilityGranted,
                        buttonTitle: "Open Settings",
                        action: permissions.requestAccessibility
                    )
                    shortcutStep
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 4)
            }
            .scrollBounceBehavior(.basedOnSize)

            footer
                .padding(.horizontal, 28)
                .padding(.vertical, 16)
        }
        .frame(width: 540, height: min(660, (NSScreen.main?.visibleFrame.height ?? 680) - 20))
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { permissions.start() }
        .onDisappear { permissions.stop() }
        .preferredColorScheme(settings.appAppearance.colorScheme)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 54, height: 54)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Welcome to Lora Voice")
                    .font(.system(size: 23, weight: .semibold))
                Text("Dictate in any app with AssemblyAI.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Steps

    private var apiKeyStep: some View {
        StepCard(number: 1, title: "Connect AssemblyAI", done: keyDone) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 4) {
                    Text("Paste an API key from your AssemblyAI dashboard.")
                        .foregroundStyle(.secondary)
                    Link("Get a key", destination: AssemblyAILinks.apiKeys)
                }
                .font(.callout)

                APIKeyField(key: $keyDraft)
                    .onSubmit(saveKey)
                    .onChange(of: keyDraft) { _, _ in
                        if keyCheck != .checking { keyCheck = .idle }
                    }

                HStack(spacing: 10) {
                    APIKeyStatusLabel(state: keyCheck, hasKey: settings.hasAssemblyAIApiKey && keyDraft == settings.assemblyAIApiKey)
                    Spacer(minLength: 8)
                    Button(keyDraft == settings.assemblyAIApiKey && settings.hasAssemblyAIApiKey ? "Verify" : "Save", action: saveKey)
                        .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || keyCheck == .checking)
                }
            }
        }
    }

    private func permissionStep(
        number: Int,
        title: String,
        detail: String,
        done: Bool,
        buttonTitle: String,
        action: @escaping () -> Void
    ) -> some View {
        StepCard(number: number, title: title, done: done) {
            HStack(alignment: .center, spacing: 12) {
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if done {
                    Text("Allowed")
                        .font(.callout)
                        .foregroundStyle(.green)
                } else {
                    Button(buttonTitle, action: action)
                }
            }
        }
    }

    private var shortcutStep: some View {
        StepCard(number: 4, title: "Choose your dictation shortcut", done: shortcutDone) {
            if capturing {
                HStack {
                    ShortcutCaptureField(pending: $pendingShortcut, onCancel: endCapture)
                        .frame(height: 32)
                    Button("Cancel", action: endCapture)
                        .keyboardShortcut(.cancelAction)
                    Button("Save", action: saveShortcut)
                        .keyboardShortcut(.defaultAction)
                        .disabled(pendingShortcut == nil || duplicateShortcut)
                }
                Text(duplicateShortcut ? "That shortcut is already assigned." : "Press a key combination or tap a modifier on its own.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                HStack {
                    KeyCapsView(shortcut: shortcut.description)
                    Spacer()
                    Button("Change") {
                        onShortcutCapturingChanged(true)
                        capturing = true
                    }
                    if !shortcutDone {
                        Button("Keep") { confirmedShortcut = shortcut }
                    }
                }
                Text(shortcutHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
        .onDisappear(perform: endCapture)
    }

    private var shortcutHint: String {
        switch shortcutStore.mode {
        case .auto: return "Tap to start and stop, or hold while you speak."
        case .toggle: return "Press once to start and again to stop."
        case .hold: return "Hold while you speak. Release to stop."
        }
    }

    private var duplicateShortcut: Bool {
        guard let pendingShortcut else { return false }
        return shortcutStore.activeShortcuts.dropFirst().contains(pendingShortcut)
    }

    private func saveShortcut() {
        guard let pendingShortcut, !duplicateShortcut else { return }
        var shortcuts = shortcutStore.activeShortcuts
        shortcuts[0] = pendingShortcut
        shortcutStore.activeShortcuts = shortcuts
        confirmedShortcut = pendingShortcut
        endCapture()
        onShortcutChanged()
    }

    private func endCapture() {
        guard capturing else { return }
        capturing = false
        pendingShortcut = nil
        onShortcutCapturingChanged(false)
    }

    private var footer: some View {
        HStack {
            Text("You can change all of this later in Settings.")
                .font(.caption)
                .foregroundStyle(.tertiary)
            Spacer()
            Button(allDone ? "Start Dictating" : "Done") {
                commitDraftIfNeeded()
                onFinish()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(!shortcutDone || (!settings.hasAssemblyAIApiKey && keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
        }
    }

    // MARK: - Actions

    /// Verifies the key with AssemblyAI, then saves it unless AssemblyAI explicitly rejected it.
    /// A network failure still saves, so setup works offline and the error surfaces later.
    private func saveKey() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        keyDraft = key
        keyCheck = .checking
        Task { @MainActor in
            let result = await AssemblyAIKeyValidator.validate(key)
            guard keyDraft == key else { return }
            switch result {
            case .valid:
                settings.assemblyAIApiKey = key
                keyCheck = .valid
            case .invalid:
                keyCheck = .invalid
            case .unverified(let message):
                settings.assemblyAIApiKey = key
                keyCheck = .unverified(message)
            }
        }
    }

    /// "Done" with a pasted but unsaved key keeps it rather than silently discarding it.
    private func commitDraftIfNeeded() {
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty, key != settings.assemblyAIApiKey, keyCheck != .invalid {
            settings.assemblyAIApiKey = key
        }
    }
}

/// A numbered step that turns into a green check when complete.
private struct StepCard<Content: View>: View {
    let number: Int
    let title: String
    let done: Bool
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle()
                    .fill(done ? AnyShapeStyle(Color.green.gradient) : AnyShapeStyle(Color.secondary.opacity(0.15)))
                if done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                } else {
                    Text("\(number)")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                }
            }
            .frame(width: 24, height: 24)
            .animation(.spring(duration: 0.3), value: done)
            .accessibilityLabel(done ? "Step \(number), done" : "Step \(number)")

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.headline)
                content
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        // Same borderless, softly filled surface as the grouped forms in Settings.
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(.quinary)
        )
    }
}
