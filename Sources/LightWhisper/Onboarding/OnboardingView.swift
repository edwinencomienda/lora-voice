import AppKit
import LightWhisperCore
import SwiftUI

/// First-run setup: everything LightWhisper needs on one screen, in order. Each step ticks off
/// live as it's satisfied (permissions are polled), so the user never has to guess what's left.
struct OnboardingView: View {
    @ObservedObject var settings: AppSettings
    let onFinish: () -> Void

    @StateObject private var permissions = PermissionsMonitor()
    @State private var keyDraft: String
    @State private var keyCheck: APIKeyCheckState = .idle

    private let shortcut = ShortcutStore.shared.activeShortcuts.first?.description
        ?? KeyboardShortcut.defaultShortcut.description
    private let shortcutMode = ShortcutStore.shared.mode

    init(settings: AppSettings, onFinish: @escaping () -> Void) {
        self.settings = settings
        self.onFinish = onFinish
        _keyDraft = State(initialValue: settings.assemblyAIApiKey)
    }

    private var keyDone: Bool { settings.hasAssemblyAIApiKey && keyCheck != .invalid }
    private var allDone: Bool { keyDone && permissions.microphoneGranted && permissions.accessibilityGranted }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.top, 36)
                .padding(.bottom, 24)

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
            }
            .padding(.horizontal, 28)

            tryItHint
                .padding(.horizontal, 28)
                .padding(.top, 18)

            Spacer(minLength: 20)

            footer
                .padding(.horizontal, 28)
                .padding(.bottom, 24)
        }
        .frame(width: 540)
        .frame(minHeight: 640)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { permissions.start() }
        .onDisappear { permissions.stop() }
        .preferredColorScheme(settings.appAppearance.colorScheme)
    }

    // MARK: - Header

    private var header: some View {
        VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)
            Text("Welcome to LightWhisper")
                .font(.system(size: 24, weight: .semibold))
            Text("Fast, accurate dictation in any app, powered by AssemblyAI.")
                .font(.callout)
                .foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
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

    private var tryItHint: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .foregroundStyle(allDone ? Color.accentColor : Color.secondary)
            Text("Then press")
            KeyCapsView(shortcut: shortcut)
            Text(shortcutMode == .hold ? "and hold it while you speak." : "in any app, speak, and press it again.")
        }
        .font(.callout)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity)
        .opacity(allDone ? 1 : 0.7)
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
            .disabled(!settings.hasAssemblyAIApiKey && keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
