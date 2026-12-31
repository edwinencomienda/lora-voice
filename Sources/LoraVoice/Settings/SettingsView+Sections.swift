import AppKit
@preconcurrency import AVFoundation
import LoraVoiceCore
import SwiftUI

extension SettingsView {
    // MARK: - AssemblyAI

    var assemblyAISection: some View {
        Form {
            Section {
                Toggle(isOn: binding(\.offlineMode)) {
                    Text("Offline mode (experimental)")
                    Text("Transcribes on this Mac with TinyASR. No live preview, and no cleanup of fillers or self-corrections.")
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    APIKeyField(key: binding(\.assemblyAIApiKey) { _ in keyCheck = .idle })
                    HStack(spacing: 10) {
                        APIKeyStatusLabel(state: keyCheck, hasKey: settings.hasAssemblyAIApiKey)
                        Spacer(minLength: 8)
                        Button("Verify") { verifyAPIKey() }
                            .disabled(!settings.hasAssemblyAIApiKey || keyCheck == .checking)
                    }
                }
                .padding(.vertical, 2)
            } header: {
                Text("API Key")
            } footer: {
                HStack(alignment: .firstTextBaseline) {
                    Text("Stored encrypted on this Mac and sent only to AssemblyAI.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Link("Get an API key", destination: AssemblyAILinks.apiKeys)
                }
                .font(.caption)
                .formFooterLayout()
            }

            Section {
                Picker("Topic", selection: binding(\.dictationTopic)) {
                    ForEach(DictationTopic.allCases) { topic in
                        Text(topic.displayName).tag(topic)
                    }
                }
                if settings.dictationTopic == .custom {
                    TextField(
                        "Description",
                        text: binding(\.dictationCustomTopic),
                        prompt: Text("e.g. A real-estate agent dictating listings and client emails"),
                        axis: .vertical
                    )
                    .lineLimit(2...5)
                }
            } header: {
                Text("Context")
            } footer: {
                Text(dictationTopicCaption)
                    .formFooterStyle()
            }

            Section {
                Toggle(isOn: binding(\.useNearbyText)) {
                    Text("Use it for better accuracy")
                    Text("Sends a little of the text before your cursor, and your last few dictations, to AssemblyAI as a hint.")
                }
                Toggle(isOn: binding(\.contextAwarePaste)) {
                    Text("Context-aware paste")
                    Text("Adds a space and fixes capitals to fit it. Stays on this Mac.")
                }
            } header: {
                Text("Text Before Your Cursor")
            } footer: {
                Text("Read once when you start talking. Never password fields, other windows, or your clipboard. API keys, passwords, and card numbers are removed before anything is sent.")
                    .formFooterStyle()
            }

            Section {
                LabeledContent("Model", value: "Universal-3.5 Pro")
                LabeledContent("Language", value: "English")
                LabeledContent("Cleanup") {
                    Text("Built in: fillers, self-corrections, punctuation")
                        .multilineTextAlignment(.trailing)
                }
            } header: {
                Text("AssemblyAI Dictation")
            } footer: {
                HStack(spacing: 14) {
                    Link("Dictation docs", destination: AssemblyAILinks.dictationDocs)
                    Link("Pricing", destination: AssemblyAILinks.pricing)
                }
                .font(.caption)
                .formFooterLayout()
            }
        }
    }

    private var dictationTopicCaption: String {
        switch settings.dictationTopic {
        case .general:
            return "No topic is sent. Describing what you usually dictate helps AssemblyAI pick the right words."
        case .custom:
            if settings.dictationCustomTopic.count > DictationTopic.maxPromptCharacters {
                return "Only the first \(DictationTopic.maxPromptCharacters.formatted()) characters are sent."
            }
            return "Describe who is speaking and what about. Leave empty to send no topic."
        default:
            return "Helps AssemblyAI pick the right words for what you usually dictate."
        }
    }

    func verifyAPIKey() {
        let key = settings.assemblyAIApiKey
        keyCheck = .checking
        Task { @MainActor in
            let result = await AssemblyAIKeyValidator.validate(key)
            // Ignore the result if the key was edited while the check ran.
            guard settings.assemblyAIApiKey == key else { return }
            switch result {
            case .valid: keyCheck = .valid
            case .invalid: keyCheck = .invalid
            case .unverified(let message): keyCheck = .unverified(message)
            }
        }
    }

    // MARK: - Vocabulary

    private var trimmedNewVocabularyWord: String {
        newVocabularyWord.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var newVocabularyWordIsDuplicate: Bool {
        let word = trimmedNewVocabularyWord
        return !word.isEmpty && settings.vocabulary.contains { $0.caseInsensitiveCompare(word) == .orderedSame }
    }

    private var canAddVocabularyWord: Bool {
        !trimmedNewVocabularyWord.isEmpty && !newVocabularyWordIsDuplicate
    }

    var vocabularySection: some View {
        Form {
            Section {
                Toggle(isOn: binding(\.vocabularyEnabled)) {
                    Text("Use custom vocabulary")
                    Text("Help AssemblyAI recognize names, brands, and jargon.")
                }
            }

            Section {
                HStack(spacing: 8) {
                    TextField("New word", text: $newVocabularyWord, prompt: Text("Add a word or name"))
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addVocabularyWord)
                    Button("Add", action: addVocabularyWord)
                        .disabled(!canAddVocabularyWord)
                }

                if newVocabularyWordIsDuplicate {
                    Text("\u{201C}\(trimmedNewVocabularyWord)\u{201D} is already in your vocabulary.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if settings.vocabulary.isEmpty {
                    Text("No words yet.")
                        .foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(Array(settings.vocabulary.enumerated()), id: \.offset) { index, word in
                            vocabularyChip(word, index: index)
                        }
                    }
                    .padding(.vertical, 4)
                }
            } header: {
                HStack {
                    Text("Words")
                    Spacer()
                    if !settings.vocabulary.isEmpty {
                        Text(settings.vocabulary.count.formatted())
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Up to 100 words are sent to AssemblyAI as key terms with each dictation, and close misspellings are corrected on this Mac afterwards.")
                    .formFooterStyle()
            }
            .opacity(settings.vocabularyEnabled ? 1 : 0.5)

            learnedWordsSection
        }
    }

    private var learnedWordsSection: some View {
        let learned = settings.learnedTerms
        return Section {
            Toggle(isOn: binding(\.learnWordsFromHistory)) {
                Text("Learn words from history")
                Text("Names and terms you've dictated at least twice are sent as key terms too.")
            }
            if settings.learnWordsFromHistory {
                if learned.isEmpty {
                    Text("Nothing learned yet.")
                        .foregroundStyle(.secondary)
                } else {
                    FlowLayout(spacing: 6, lineSpacing: 6) {
                        ForEach(learned, id: \.self) { word in
                            chip(word, removeHelp: "Forget \(word)") { settings.removeLearnedTerm(word) }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        } header: {
            HStack {
                Text("Learned From History")
                Spacer()
                if settings.learnWordsFromHistory, !learned.isEmpty {
                    Text(learned.count.formatted())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text("Hints only: learned words help AssemblyAI recognize them but never change your text. Remove one to stop it being learned again.")
                .formFooterStyle()
        }
    }

    private func vocabularyChip(_ word: String, index: Int) -> some View {
        chip(word, removeHelp: "Remove \(word)") { removeVocabularyWord(at: index) }
    }

    private func chip(_ word: String, removeHelp: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Text(word)
                .font(.callout)
            Button {
                onRemove()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help(removeHelp)
            .accessibilityLabel(removeHelp)
        }
        .padding(.leading, 10)
        .padding(.trailing, 5)
        .padding(.vertical, 4)
        .background(Color.secondary.opacity(0.12), in: Capsule())
    }

    private func addVocabularyWord() {
        guard canAddVocabularyWord else { return }
        settings.vocabulary.append(trimmedNewVocabularyWord)
        newVocabularyWord = ""
    }

    private func removeVocabularyWord(at index: Int) {
        guard settings.vocabulary.indices.contains(index) else { return }
        settings.vocabulary.remove(at: index)
    }

    // MARK: - Shortcuts

    var shortcutsSection: some View {
        Form {
            Section {
                ForEach(Array(shortcuts.enumerated()), id: \.offset) { index, shortcut in
                    HStack(spacing: 10) {
                        KeyCapsView(shortcut: shortcut.description)
                        Spacer()
                        Button("Change") { beginCapture(at: index) }
                            .disabled(capturingShortcutIndex != nil)
                        Button {
                            removeShortcut(at: index)
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .disabled(shortcuts.count == 1 || capturingShortcutIndex != nil)
                        .help("Remove shortcut")
                        .accessibilityLabel("Remove shortcut")
                    }
                }

                if let capturingShortcutIndex {
                    VStack(alignment: .leading, spacing: 10) {
                        ShortcutCaptureField(pending: $pendingShortcut, onCancel: endCapture)
                            .frame(height: 44)
                        HStack {
                            Spacer()
                            Button("Cancel", action: endCapture)
                                .keyboardShortcut(.cancelAction)
                            Button("Save") {
                                if let pendingShortcut { setShortcut(pendingShortcut, at: capturingShortcutIndex) }
                                endCapture()
                            }
                            .keyboardShortcut(.defaultAction)
                            .disabled(pendingShortcut == nil)
                        }
                    }
                    .onDisappear(perform: endCapture)
                    .padding(.vertical, 2)
                } else {
                    Button {
                        beginCapture(at: shortcuts.count)
                    } label: {
                        Label("Add Shortcut", systemImage: "plus")
                    }
                    .buttonStyle(.borderless)
                }
            } header: {
                Text("Recording Shortcuts")
            } footer: {
                Text("Use a modifier with a key, a single modifier on its own (left and right are distinct), or Home, End, Page Up, or Page Down.")
                    .formFooterStyle()
            }

            Section {
                Picker("Behavior", selection: Binding(
                    get: { shortcutMode },
                    set: { newValue in
                        shortcutStore.mode = newValue
                        onShortcutChanged()
                    }
                )) {
                    ForEach(ShortcutMode.allCases, id: \.self) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(shortcutModeDescription)
                    .formFooterStyle()
            }

            Section("While Dictating") {
                LabeledContent("Cancel without pasting") {
                    KeyCapsView(shortcut: "Esc")
                }
            }
        }
    }

    private var shortcutModeDescription: String {
        switch shortcutMode {
        case .toggle: return "Press once to start recording and again to stop."
        case .hold: return "Hold to record; release to stop."
        case .auto: return "Tap to start and tap again to stop, or hold to record and release to stop."
        }
    }

    private func beginCapture(at index: Int) {
        pendingShortcut = nil
        capturingShortcutIndex = index
        onShortcutCapturingChanged(true)
    }

    private func endCapture() {
        guard capturingShortcutIndex != nil else { return }
        capturingShortcutIndex = nil
        pendingShortcut = nil
        onShortcutCapturingChanged(false)
    }

    private func setShortcut(_ shortcut: KeyboardShortcut, at index: Int) {
        guard !shortcuts.enumerated().contains(where: { $0.offset != index && $0.element == shortcut }) else {
            showToast("That shortcut is already assigned")
            return
        }
        var shortcuts = self.shortcuts
        if index == shortcuts.count {
            shortcuts.append(shortcut)
        } else {
            shortcuts[index] = shortcut
        }
        shortcutStore.activeShortcuts = shortcuts
        onShortcutChanged()
    }

    private func removeShortcut(at index: Int) {
        guard shortcuts.count > 1, shortcuts.indices.contains(index) else { return }
        var shortcuts = self.shortcuts
        shortcuts.remove(at: index)
        shortcutStore.activeShortcuts = shortcuts
        onShortcutChanged()
    }

    // MARK: - Microphone

    var microphoneSection: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { micUseSystemDefault },
                    set: { newValue in
                        micUseSystemDefault = newValue
                        MicrophoneStore.shared.useSystemDefault = newValue
                    }
                )) {
                    Text("Use system default")
                    Text("Follow the input device selected in macOS.")
                }

                if !micUseSystemDefault {
                    if microphoneGroups.isEmpty {
                        Text("No microphones found.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(Array(microphoneGroups.enumerated()), id: \.element.displayed.uid) { index, group in
                            microphoneRow(index: index, group: group)
                        }
                        .onMove(perform: moveMicrophones)
                    }
                }
            } header: {
                Text("Input")
            } footer: {
                if !micUseSystemDefault {
                    Text("Lora Voice uses the first connected microphone. Drag to reorder.")
                        .formFooterStyle()
                }
            }

            Section("Recording") {
                Toggle(isOn: binding(\.micInputBoostEnabled)) {
                    Text("Raise input volume while recording")
                    Text("Sets the microphone to 100% and restores your level when you stop.")
                }
                Toggle(isOn: binding(\.autoGainEnabled)) {
                    Text("Auto gain")
                    Text("Lifts quiet speech to a consistent level without amplifying background noise.")
                }
                Picker(selection: binding(\.microphoneWarmDuration) { _ in onMicrophoneWarmDurationChanged() }) {
                    ForEach(MicrophoneWarmDuration.allCases) { duration in
                        Text(duration.displayName).tag(duration)
                    }
                } label: {
                    Text("Keep microphone warm")
                    if activeMicrophoneIsBluetooth {
                        Text("Bluetooth mics take ~0.5 s to wake when cold. Keeping it warm makes back-to-back dictations instant.")
                    } else {
                        Text("Keeps the mic open after a recording so the next one starts instantly.")
                    }
                }
            }
        }
    }

    private var activeMicrophoneIsBluetooth: Bool {
        if let uid = resolvedMicUID, let device = inputDevices.first(where: { $0.uid == uid }) {
            return device.isBluetooth
        }
        return MicrophoneStore.shared.isBluetoothInputDevice(uid: resolvedMicUID)
    }

    private var microphoneGroups: [MicrophonePriorityGroup] {
        let saved = micPriorityList.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        let connected = inputDevices.map { MicrophoneIdentity(uid: $0.uid, name: $0.name) }
        return MicrophonePriorityResolver.groups(priority: saved, connected: connected)
    }

    private var resolvedMicUID: String? {
        MicrophoneStore.shared.resolvedDeviceUID(connectedDevices: inputDevices)
    }

    private func microphoneRow(index: Int, group: MicrophonePriorityGroup) -> some View {
        let mic = group.displayed
        let connected = group.isConnected
        let isActive = mic.uid == resolvedMicUID
        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal")
                .foregroundStyle(.tertiary)
                .help("Drag to reorder")
            Text("\(index + 1)")
                .font(.callout.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 14, alignment: .trailing)
            Text(mic.name)
                .foregroundStyle(connected ? .primary : .secondary)
                .lineLimit(1)
            if isActive {
                Text("In use")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.green.opacity(0.12), in: Capsule())
            } else if !connected {
                Text("Disconnected")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if !connected {
                // Only disconnected devices can be forgotten — a connected one would just be
                // re-added on the next device sync.
                Button {
                    removeMicrophone(uid: mic.uid)
                } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Forget this microphone")
                .accessibilityLabel("Forget \(mic.name)")
            }
        }
        .contentShape(Rectangle())
        .contextMenu {
            Button("Move to Top") { moveMicrophones(from: IndexSet(integer: index), to: 0) }
                .disabled(index == 0)
            Button("Move Up") { moveMicrophones(from: IndexSet(integer: index), to: index - 1) }
                .disabled(index == 0)
            Button("Move Down") { moveMicrophones(from: IndexSet(integer: index), to: index + 2) }
                .disabled(index >= microphoneGroups.count - 1)
        }
    }

    private func removeMicrophone(uid: String) {
        micPriorityList.removeAll { $0.uid == uid }
        MicrophoneStore.shared.priorityList = micPriorityList
    }

    private func moveMicrophones(from source: IndexSet, to destination: Int) {
        var groups = microphoneGroups
        groups.move(fromOffsets: source, toOffset: destination)
        micPriorityList = groups.flatMap { $0.saved.map { KnownMicrophone(uid: $0.uid, name: $0.name) } }
        MicrophoneStore.shared.priorityList = micPriorityList
    }

    // MARK: - Sound

    var soundSection: some View {
        Form {
            Section("Sound Effects") {
                Picker("Sound", selection: binding(\.soundEffectSet) { previewSoundEffect($0) }) {
                    ForEach(SoundEffectSet.allCases) { set in
                        Text(set.displayName).tag(set)
                    }
                }
                .pickerStyle(.menu)

                LabeledContent("Volume") {
                    HStack(spacing: 10) {
                        Slider(value: binding(\.soundVolume), in: 0...AppSettings.maxSoundVolume)
                            .frame(maxWidth: 240)
                        Text("\(Int((settings.soundVolume * 100).rounded()))%")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .trailing)
                    }
                }
            }

            Section {
                Picker("Other apps' audio", selection: binding(\.systemAudioWhileRecording)) {
                    ForEach(SystemAudioSetting.allCases) { setting in
                        Text(setting.displayName).tag(setting)
                    }
                }
                .pickerStyle(.segmented)

                if settings.systemAudioWhileRecording == .lower {
                    LabeledContent("Lower to") {
                        HStack(spacing: 10) {
                            Slider(
                                value: Binding(
                                    get: { Double(settings.systemAudioLowerPercent) },
                                    set: { settings.systemAudioLowerPercent = Int($0.rounded()) }
                                ),
                                in: 0...100,
                                step: 5
                            )
                            .frame(maxWidth: 240)
                            Text("\(settings.systemAudioLowerPercent)%")
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 42, alignment: .trailing)
                        }
                    }
                }
            } header: {
                Text("While Recording")
            } footer: {
                Group {
                    if outputVolume.isActive {
                        Text("Recording now · system volume \(outputVolume.liveOutputVolume.map { "\($0)%" } ?? "…")")
                    } else {
                        Text("Your original volume fades back in when you stop.")
                    }
                }
                .formFooterStyle()
            }
        }
    }

    private func previewSoundEffect(_ set: SoundEffectSet) {
        let cues: [SoundEffectSet.Cue] = set.playsOnRelease ? [.start, .stop] : [.start]
        let items = cues.compactMap { cue -> AVPlayerItem? in
            guard let resource = set.resource(cue),
                  let url = Bundle.loraVoiceResources.url(forResource: resource.name, withExtension: resource.ext,
                                                           subdirectory: "Resources/Sounds") else { return nil }
            return AVPlayerItem(url: url)
        }
        previewPlayer?.pause()
        let player = AVQueuePlayer(items: items)
        player.volume = Float(settings.soundVolume)
        previewPlayer = player
        player.play()
    }

    // MARK: - Appearance

    var appearanceSection: some View {
        Form {
            Section {
                Picker("Theme", selection: binding(\.appAppearance) { _ in settings.applyAppearance() }) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }

            Section {
                Picker("Animation", selection: binding(\.waveformStyle)) {
                    ForEach(WaveformStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .pickerStyle(.segmented)

                Toggle(isOn: binding(\.livePreview)) {
                    Text("Live transcription preview")
                    Text("Show draft text above the recorder while you speak. AssemblyAI charges extra for preview time.")
                }

                Toggle(isOn: binding(\.recordingIndicatorFollowsCursor)) {
                    Text("Follow cursor")
                    Text("Show the indicator just above your cursor each time you record.")
                }

                Toggle(isOn: binding(\.alwaysShowMiniRecorder) { onAlwaysOnChanged($0) }) {
                    Text("Always show mini recorder")
                    Text("Keep a small microphone button on screen. Click to start or stop recording, or drag to move it.")
                }
            } header: {
                Text("Recording Indicator")
            } footer: {
                Text("The animation responds to your voice. A spinner appears while your dictation is being transcribed. Drag the recorder to move it.")
                    .formFooterStyle()
            }
        }
    }

    // MARK: - Advanced

    var advancedSection: some View {
        Form {
            Section {
                Toggle(isOn: Binding(
                    get: { loginItemController.startsAtLogin },
                    set: { loginItemController.setStartsAtLogin($0) }
                )) {
                    Text("Start at login")
                    if let message = loginItemController.statusMessage {
                        Text(message).foregroundStyle(.red)
                    } else {
                        Text("Launch Lora Voice in the menu bar when you log in.")
                    }
                }
            }

            Section {
                LabeledContent("Recording tail") {
                    HStack(spacing: 6) {
                        TextField("Recording tail", text: $recordingTailText)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 64)
                            .onSubmit(commitRecordingTail)
                            .onChange(of: recordingTailText) { _, newValue in
                                if let ms = Int(newValue.filter(\.isNumber)) {
                                    settings.recordingTailMilliseconds = ms
                                }
                            }
                        Text("ms")
                            .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Keeps capturing briefly after you stop so a fast final word isn't clipped. Default \(AppSettings.defaultRecordingTailMilliseconds) ms, up to 2000 ms.")
                    .formFooterStyle()
            }

            updatesSection

            Section("Permissions") {
                permissionRow(
                    title: "Microphone",
                    detail: "Records your voice while dictating.",
                    granted: permissions.microphoneGranted,
                    action: permissions.requestMicrophone
                )
                permissionRow(
                    title: "Accessibility",
                    detail: "Global shortcuts and pasting into other apps.",
                    granted: permissions.accessibilityGranted,
                    action: permissions.requestAccessibility
                )
            }

            Section {
                LabeledContent("Recordings") {
                    Button("Show in Finder") {
                        if let url = try? FileLocations.recordingsDirectory() {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                LabeledContent("Setup guide") {
                    Button("Open…", action: onShowSetupGuide)
                }
            }
        }
    }

    private var updatesSection: some View {
        Section {
            Toggle(isOn: binding(\.checkForUpdates) { enabled in
                if enabled { updateChecker.checkIfDue() }
            }) {
                Text("Check for updates automatically")
                Text("Once a day, asks GitHub for the latest version number. Nothing else is sent.")
            }
            LabeledContent("Version \(UpdateChecker.currentVersion?.description ?? "(development build)")") {
                HStack(spacing: 8) {
                    switch updateChecker.state {
                    case .checking:
                        ProgressView().controlSize(.small)
                    case .available(let version):
                        Button("Download \(version)…") { updateChecker.openAvailableRelease() }
                            .buttonStyle(.borderedProminent)
                    case .upToDate:
                        Text("Up to date").foregroundStyle(.secondary)
                    case .failed:
                        Text("Couldn't check").foregroundStyle(.secondary)
                    case .idle:
                        EmptyView()
                    }
                    Button("Check Now") { Task { await updateChecker.check() } }
                        .disabled(updateChecker.isChecking)
                }
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("To update, download the new version and drag it to Applications. Your settings and history are kept.")
                .formFooterStyle()
        }
    }

    private func permissionRow(title: String, detail: String, granted: Bool, action: @escaping () -> Void) -> some View {
        LabeledContent {
            if granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
            } else {
                Button("Allow…", action: action)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }

    private func commitRecordingTail() {
        let digits = recordingTailText.filter(\.isNumber)
        let clamped = min(2000, max(0, Int(digits) ?? AppSettings.defaultRecordingTailMilliseconds))
        settings.recordingTailMilliseconds = clamped
        recordingTailText = String(clamped)
    }

    // MARK: - Text replacement (hidden from the sidebar for now)

    var textReplacementsSection: some View {
        Form {
            Section {
                HStack(spacing: 8) {
                    TextField("Misheard", text: $newReplacementOriginal, prompt: Text("Misheard text"))
                        .labelsHidden()
                        .onSubmit(addTextReplacement)
                    Image(systemName: "arrow.right")
                        .foregroundStyle(.secondary)
                    TextField("Replacement", text: $newReplacementTarget, prompt: Text("Replace with"))
                        .labelsHidden()
                        .onSubmit(addTextReplacement)
                    Button("Add", action: addTextReplacement)
                        .disabled(
                            newReplacementOriginal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                || newReplacementTarget.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        )
                }
                .textFieldStyle(.roundedBorder)

                ForEach(settings.textReplacements) { item in
                    HStack {
                        Text(item.original)
                        Image(systemName: "arrow.right")
                            .foregroundStyle(.secondary)
                        Text(item.replacement)
                        Spacer()
                        Button {
                            settings.textReplacements.removeAll { $0.id == item.id }
                        } label: {
                            Image(systemName: "minus.circle")
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text("Whenever the misheard text appears (as a whole word or phrase, ignoring case), it's replaced in the final output.")
                    .formFooterStyle()
            }
        }
    }

    private func addTextReplacement() {
        let original = newReplacementOriginal.trimmingCharacters(in: .whitespacesAndNewlines)
        let target = newReplacementTarget.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !original.isEmpty, !target.isEmpty else { return }
        if !settings.textReplacements.contains(where: { $0.original.caseInsensitiveCompare(original) == .orderedSame }) {
            settings.textReplacements.append(TextReplacement(original: original, replacement: target))
        }
        newReplacementOriginal = ""
        newReplacementTarget = ""
    }
}
