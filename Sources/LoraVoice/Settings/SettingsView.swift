import AppKit
@preconcurrency import AVFoundation
import Foundation
import LoraVoiceCore
import SwiftUI

/// The Settings window: a System Settings–style sidebar with one grouped form per section.
/// Every control binds straight to `AppSettings`, which persists on set and publishes changes,
/// so there is no separate "Save" step and no mirrored state to keep in sync.
struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var outputVolume: OutputVolumeController
    @ObservedObject var loginItemController: LoginItemController
    let onShortcutChanged: () -> Void
    let onShortcutCapturingChanged: (Bool) -> Void
    let onAlwaysOnChanged: (Bool) -> Void
    let onMicrophoneWarmDurationChanged: () -> Void
    let onShowSetupGuide: () -> Void

    @State var selectedSection: SettingsSection
    // Back/forward history, like System Settings' toolbar arrows.
    @State private var backStack: [SettingsSection] = []
    @State private var forwardStack: [SettingsSection] = []
    @State private var isNavigatingHistory = false
    @State private var sidebarSearch = ""

    // Shortcuts (ShortcutStore isn't observable, so it's mirrored here).
    @State var shortcuts: [KeyboardShortcut]
    @State var shortcutMode: ShortcutMode
    @State var capturingShortcutIndex: Int?
    @State var pendingShortcut: KeyboardShortcut?

    // Vocabulary and text replacement inputs.
    @State var newVocabularyWord = ""
    @State var newReplacementOriginal = ""
    @State var newReplacementTarget = ""

    // Microphone (MicrophoneStore posts notifications rather than publishing).
    @State var inputDevices: [AudioInputDevice] = []
    @State var micUseSystemDefault: Bool = MicrophoneStore.shared.useSystemDefault
    @State var micPriorityList: [KnownMicrophone] = MicrophoneStore.shared.priorityList

    @State var recordingTailText: String
    @State var keyCheck: APIKeyCheckState = .idle
    @State var toast: String?
    @State var previewPlayer: AVPlayer?
    @State var hoveredHistoryItemID: UUID?
    @StateObject var historyPlayback = HistoryPlaybackController()
    @StateObject var permissions = PermissionsMonitor()
    @ObservedObject var updateChecker = UpdateChecker.shared

    init(
        settings: AppSettings,
        outputVolume: OutputVolumeController,
        loginItemController: LoginItemController,
        onShortcutChanged: @escaping () -> Void,
        onShortcutCapturingChanged: @escaping (Bool) -> Void,
        onAlwaysOnChanged: @escaping (Bool) -> Void,
        onMicrophoneWarmDurationChanged: @escaping () -> Void,
        onShowSetupGuide: @escaping () -> Void,
        initialSection: SettingsSection = .home
    ) {
        self.settings = settings
        self.outputVolume = outputVolume
        self.loginItemController = loginItemController
        self.onShortcutChanged = onShortcutChanged
        self.onShortcutCapturingChanged = onShortcutCapturingChanged
        self.onAlwaysOnChanged = onAlwaysOnChanged
        self.onMicrophoneWarmDurationChanged = onMicrophoneWarmDurationChanged
        self.onShowSetupGuide = onShowSetupGuide
        _selectedSection = State(initialValue: initialSection)
        _shortcuts = State(initialValue: ShortcutStore.shared.activeShortcuts)
        _shortcutMode = State(initialValue: ShortcutStore.shared.mode)
        _recordingTailText = State(initialValue: String(settings.recordingTailMilliseconds))
    }

    var body: some View {
        NavigationSplitView {
            sidebar
        } detail: {
            detail
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                ControlGroup {
                    Button(action: goBack) {
                        Label("Back", systemImage: "chevron.left")
                    }
                    .disabled(backStack.isEmpty)
                    .help("Back")
                    Button(action: goForward) {
                        Label("Forward", systemImage: "chevron.right")
                    }
                    .disabled(forwardStack.isEmpty)
                    .help("Forward")
                }
                .controlGroupStyle(.navigation)
            }
        }
        .onChange(of: selectedSection) { oldValue, _ in
            guard !isNavigatingHistory else { return }
            backStack.append(oldValue)
            forwardStack.removeAll()
        }
        .preferredColorScheme(settings.appAppearance.colorScheme)
        .onReceive(NotificationCenter.default.publisher(for: MicrophoneStore.selectedDeviceDidChangeNotification, object: MicrophoneStore.shared)) { _ in
            reloadMicrophoneState()
        }
        .onReceive(NotificationCenter.default.publisher(for: SettingsSection.navigateNotification)) { note in
            if let raw = note.userInfo?["section"] as? String, let section = SettingsSection(rawValue: raw) {
                selectedSection = section
            }
        }
        .onAppear {
            reloadMicrophoneState()
            loginItemController.refresh()
            permissions.start()
            updateChecker.checkIfDue()
        }
        .onDisappear {
            permissions.stop()
            historyPlayback.stop()
        }
    }

    // MARK: - Layout

    private var sidebar: some View {
        List(selection: $selectedSection) {
            ForEach(Array(filteredSidebarGroups.enumerated()), id: \.offset) { _, group in
                Section {
                    ForEach(group) { section in
                        Label {
                            Text(section.title)
                        } icon: {
                            SettingsIconTile(systemName: section.icon, tint: section.tint)
                        }
                        .tag(section)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .toolbar(removing: .sidebarToggle)
        .searchable(text: $sidebarSearch, placement: .sidebar, prompt: "Search")
        .navigationSplitViewColumnWidth(min: 215, ideal: 230, max: 280)
    }

    /// Sidebar groups narrowed by the search field (matches titles and section keywords).
    private var filteredSidebarGroups: [[SettingsSection]] {
        let query = sidebarSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return SettingsSection.sidebarGroups }
        return SettingsSection.sidebarGroups
            .map { $0.filter { $0.matches(query) } }
            .filter { !$0.isEmpty }
    }

    private var detail: some View {
        sectionContent
            .formStyle(.grouped)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle(selectedSection.title)
            .overlay(alignment: .bottom) {
                if let toast {
                    ToastView(message: toast)
                        .padding(.bottom, 18)
                }
            }
            .animation(.spring(duration: 0.3), value: toast)
    }

    private func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(selectedSection)
        navigateWithoutRecording(to: previous)
    }

    private func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(selectedSection)
        navigateWithoutRecording(to: next)
    }

    private func navigateWithoutRecording(to section: SettingsSection) {
        isNavigatingHistory = true
        selectedSection = section
        DispatchQueue.main.async { isNavigatingHistory = false }
    }

    @ViewBuilder
    private var sectionContent: some View {
        switch selectedSection {
        case .home: homeSection
        case .assemblyAI: assemblyAISection
        case .vocabulary: vocabularySection
        case .shortcuts: shortcutsSection
        case .microphone: microphoneSection
        case .audio: soundSection
        case .appearance: appearanceSection
        case .advanced: advancedSection
        case .textReplacements: textReplacementsSection
        }
    }

    // MARK: - Helpers shared by the section files

    /// A binding that writes straight through to `AppSettings`, with an optional side effect.
    func binding<Value>(_ keyPath: ReferenceWritableKeyPath<AppSettings, Value>, onSet: ((Value) -> Void)? = nil) -> Binding<Value> {
        Binding(
            get: { settings[keyPath: keyPath] },
            set: { newValue in
                settings[keyPath: keyPath] = newValue
                onSet?(newValue)
            }
        )
    }

    /// Shows a short confirmation at the bottom of the pane, replacing any previous one.
    func showToast(_ message: String) {
        toast = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if toast == message { toast = nil }
        }
    }

    /// The first configured shortcut, for hints like "Press ⌥Space to start".
    var primaryShortcutDescription: String {
        shortcuts.first?.description ?? KeyboardShortcut.defaultShortcut.description
    }

    func reloadMicrophoneState() {
        inputDevices = (try? AudioInputDeviceManager.inputDevices()) ?? []
        MicrophoneStore.shared.syncKnownDevices()
        micUseSystemDefault = MicrophoneStore.shared.useSystemDefault
        micPriorityList = MicrophoneStore.shared.priorityList
    }
}
