import AppKit
import AudioToolbox
@preconcurrency import AVFoundation
import Carbon
import CoreAudio
import CryptoKit
import Darwin
import Foundation
import IOKit
import LoraVoiceCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let recordingStatus = RecordingStatus()
    private lazy var recorder = AudioRecorder(status: recordingStatus)
    private lazy var indicator = RecordingIndicatorWindow(status: recordingStatus)
    private let appSettings = AppSettings.shared
    private lazy var transcriber: Transcribing = makeTranscriber()
    /// Shown in the recording indicator and saved with each history item.
    private var transcriptionModelName: String {
        transcriber is TinyASRTranscriber ? "TinyASR (offline)" : "AssemblyAI Dictation"
    }
    private var statusItem: NSStatusItem?
    private var dictationTimeItem: NSMenuItem?
    private var dictationCountItem: NSMenuItem?
    /// "Lora Voice X.Y.Z Available…": hidden until an update check finds a newer release.
    private var updateAvailableItem: NSMenuItem?
    private var updateAvailableSeparator: NSMenuItem?
    /// Rebuilt when the main menu opens (via `menuWillOpen`) so its checkmarks always match
    /// current settings — even when the mic is changed from the Settings window.
    private weak var microphoneSubmenu: NSMenu?
    private var hotKeyManager: HotKeyManager?
    private var settingsWindow: NSWindow?
    private var onboardingWindow: NSWindow?
    private let microphoneStore = MicrophoneStore.shared
    private let defaultMicrophoneMenuValue = "__LoraVoiceSystemDefaultMicrophone__"
    private lazy var soundEffects = SoundEffectsPlayer(settings: appSettings)
    private lazy var outputVolume = OutputVolumeController(settings: appSettings)
    private lazy var inputVolume = InputVolumeController(settings: appSettings)
    private let loginItemController = LoginItemController()
    private var lastToggleDate: Date?
    private let minimumToggleInterval: TimeInterval = 0.75
    private var localEscapeMonitor: Any?
    /// Escape as a registered hot key during dictation — still delivered in password fields,
    /// where Secure Event Input hides key presses from HotKeyManager's event tap.
    private lazy var escapeHotKey = EscapeHotKey { [weak self] in
        guard let self else { return }
        if self.hasActiveDictationOperation {
            self.cancelRecording()
        } else {
            self.disarmEscapeHotKey()
        }
    }
    private var escapeHotKeyReleaseTimer: Timer?
    private var isProcessingRecording = false
    private var isStartingRecording = false
    private var activeProcessingOperationID: UUID?
    private var recordingProcessingTask: Task<Void, Never>?
    private var isCapturingShortcut = false
    private let clipboardPaster = ClipboardPaster()
    private var editorContinuation: PasteContinuation?

    private var clickCount: UInt32 {
        CGEventSource.counterForEventType(.combinedSessionState, eventType: .leftMouseDown)
            &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: .rightMouseDown)
            &+ CGEventSource.counterForEventType(.combinedSessionState, eventType: .otherMouseDown)
    }

    private var continuationEditor: pid_t? {
        guard appSettings.contextAwarePaste,
              let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier == "com.sublimetext.4" else { return nil }
        return app.processIdentifier
    }
    /// The text before the cursor, read off the main thread when recording starts (`FocusedText`).
    private var focusCapture: Task<FocusedText.Snapshot, Never>?
    /// `focusCapture`'s result once it's in, so the paste never has to wait on it.
    private var focusSnapshot: FocusedText.Snapshot?
    private var focusCaptureID = 0
    /// The last few dictations, in memory only, for the `stt_prompt` hint.
    private var recentDictations = RecentDictations()
    /// Bumped at every start, stop, and cancel so a live session that finishes opening late
    /// (after the nearby-text read) knows its recording is over.
    private var liveStartGeneration = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        appSettings.applyAppearance()
        configureApplicationMenu()
        configureMenu()
        observeMicrophoneSelectionChanges()
        installEscapeMonitor()

        hotKeyManager = HotKeyManager(
            shortcutStore: ShortcutStore.shared,
            onTrigger: { [weak self] in
                guard let self, !self.isCapturingShortcut else {
                    return
                }
                self.toggleRecording()
            },
            onPushToTalkPress: { [weak self] in
                guard let self, !self.isCapturingShortcut else {
                    return
                }
                self.handlePushToTalkPressed()
            },
            onPushToTalkDoubleTap: { [weak self] in
                guard let self, !self.isCapturingShortcut else {
                    return
                }
                self.handlePushToTalkDoubleTapped()
            },
            onPushToTalkRelease: { [weak self] in
                guard let self, !self.isCapturingShortcut else {
                    return
                }
                self.handlePushToTalkReleased()
            },
            onEscape: { [weak self] in
                guard let self, self.hasActiveDictationOperation else { return false }
                self.cancelRecording()
                return true
            }
        )
        hotKeyManager?.register()
        prewarmTranscriberIfPossible()
        soundEffects.prewarm()
        prewarmIndicatorWindow()
        // Always-on mini recorder: clicking its idle pill starts/stops recording.
        indicator.onMicTap = { [weak self] in
            guard let self, !self.isCapturingShortcut else { return }
            self.toggleRecording()
        }
        if appSettings.alwaysShowMiniRecorder {
            indicator.showAlwaysOnPill()
        }
        prewarmRecorderIfAuthorized()
        outputVolume.recoverIfNeeded()
        inputVolume.recoverIfNeeded()

        UpdateChecker.shared.checkIfDue()

        // Electron apps only expose their text fields to Accessibility when asked.
        ElectronAccessibility.start()
        // Work out learned words now so the first dictation doesn't pay for the spell checks.
        DispatchQueue.main.async { [appSettings] in _ = appSettings.learnedTerms }

        // First run (or no API key yet): walk through the few things Lora Voice needs.
        NotificationCenter.default.addObserver(
            forName: AppSettings.offlineModeDidChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.rebuildTranscriber()
                self?.prewarmTranscriberIfPossible()
            }
        }

        if !appSettings.hasCompletedOnboarding || !appSettings.canDictate {
            showOnboarding()
        }
    }

    private func configureMenu() {
        let statusItem = self.statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        self.statusItem = statusItem
        updateMenuBarIcon(isRecording: recorder.isRecording)

        let menu = NSMenu()
        menu.delegate = self

        let updateAvailableItem = menuItem(title: "", action: #selector(openAvailableUpdate))
        let updateAvailableSeparator = NSMenuItem.separator()
        menu.addItem(updateAvailableItem)
        menu.addItem(updateAvailableSeparator)
        self.updateAvailableItem = updateAvailableItem
        self.updateAvailableSeparator = updateAvailableSeparator
        refreshUpdateAvailableItem()

        let dictationTimeItem = NSMenuItem()
        dictationTimeItem.view = dictationTimeMenuView()
        menu.addItem(dictationTimeItem)
        self.dictationTimeItem = dictationTimeItem

        let dictationCountItem = NSMenuItem()
        dictationCountItem.view = dictationCountMenuView()
        menu.addItem(dictationCountItem)
        self.dictationCountItem = dictationCountItem
        menu.addItem(.separator())

        menu.addItem(menuItem(title: "Toggle Recording", action: #selector(toggleRecordingMenuItem)))
        menu.addItem(menuItem(title: "Paste Last Transcript", action: #selector(pasteLastTranscript)))
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Settings…", action: #selector(showSettingsWindow), keyEquivalent: ","))
        menu.addItem(menuItem(title: "Edit Vocabulary…", action: #selector(showVocabularySettings)))
        menu.addItem(menuItem(title: "Setup Guide…", action: #selector(showOnboardingMenuItem)))
        menu.addItem(menuItem(title: "Check for Updates…", action: #selector(checkForUpdatesMenuItem)))
        menu.addItem(.separator())
        menu.addItem(startAtLoginMenuItem())
        menu.addItem(microphoneMenuItem())
        menu.addItem(soundEffectMenuItem())
        menu.addItem(.separator())
        menu.addItem(menuItem(title: "Quit Lora Voice", action: #selector(quit), keyEquivalent: "q"))

        statusItem.menu = menu
    }

    /// The Lora Voice logo: a template image when idle (matches light and dark menu bars),
    /// drawn in the brand purple while recording.
    private func updateMenuBarIcon(isRecording: Bool) {
        guard let button = statusItem?.button else { return }
        button.image = LogoImage.menuBar(isRecording: isRecording)
        button.title = ""
        button.imagePosition = .imageOnly
    }

    /// Shows "Lora Voice X.Y.Z Available…" at the top of the menu while an update is known.
    private func refreshUpdateAvailableItem() {
        let version = UpdateChecker.shared.availableVersion
        updateAvailableItem?.title = version.map { "Lora Voice \($0) Available…" } ?? ""
        updateAvailableItem?.isHidden = version == nil
        updateAvailableSeparator?.isHidden = version == nil
    }

    @objc private func openAvailableUpdate() {
        UpdateChecker.shared.openAvailableRelease()
    }

    @objc private func checkForUpdatesMenuItem() {
        UpdateChecker.shared.checkNowAndReport()
    }

    private func menuItem(title: String, action: Selector, keyEquivalent: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        return item
    }

    private func startAtLoginMenuItem() -> NSMenuItem {
        loginItemController.refresh()
        let item = menuItem(title: "Start at Login", action: #selector(toggleStartAtLogin))
        item.state = loginItemController.startsAtLogin ? .on : .off
        return item
    }

    private func configureApplicationMenu() {
        let mainMenu = NSMenu()
        let appMenuItem = NSMenuItem()
        let editMenuItem = NSMenuItem()

        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Lora Voice", action: #selector(quit), keyEquivalent: "q")
        appMenuItem.submenu = appMenu

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        mainMenu.addItem(appMenuItem)
        mainMenu.addItem(editMenuItem)
        NSApp.mainMenu = mainMenu
    }

    @objc private func toggleRecordingMenuItem() {
        toggleRecording()
    }

    @objc private func toggleStartAtLogin() {
        loginItemController.toggleStartsAtLogin()
        configureMenu()

        if let message = loginItemController.statusMessage {
            showAlert(title: "Start at Login", message: message)
        }
    }

    // MARK: - Push to talk (separate shortcut list: press starts, release stops)

    private var pushToTalkActive = false

    private func handlePushToTalkPressed() {
        guard !isProcessingRecording, !isStartingRecording else { return }
        lastToggleDate = Date()

        if recorder.isRecording {
            pushToTalkActive = false
            stopRecording()
            return
        }

        pushToTalkActive = true
        startRecording()
    }

    private func handlePushToTalkReleased() {
        guard pushToTalkActive else { return }
        pushToTalkActive = false
        if recorder.isRecording {
            guard !isProcessingRecording else { return }
            lastToggleDate = Date()
            stopRecording()
            return
        }
        guard isStartingRecording else { return }
        Task { @MainActor in
            // A very quick press-release can land while the recorder is still starting —
            // wait briefly for it so the stop doesn't throw "not recording".
            let deadline = Date().addingTimeInterval(1)
            while !recorder.isRecording, isStartingRecording, Date() < deadline {
                try? await Task.sleep(nanoseconds: 10_000_000)
            }
            guard recorder.isRecording, !isProcessingRecording else { return }
            lastToggleDate = Date()
            stopRecording()
        }
    }

    private func handlePushToTalkDoubleTapped() {
        guard pushToTalkActive, recorder.isRecording || isStartingRecording else { return }
        pushToTalkActive = false
    }

    private func toggleRecording() {
        guard !isProcessingRecording, !isStartingRecording else {
            return
        }

        let now = Date()
        if let lastToggleDate, now.timeIntervalSince(lastToggleDate) < minimumToggleInterval {
            return
        }

        lastToggleDate = now

        if recorder.isRecording {
            stopRecording()
        } else {
            startRecording()
        }
    }

    private var hasActiveDictationOperation: Bool {
        recorder.isRecording || isStartingRecording || isProcessingRecording || recordingProcessingTask != nil || recordingStatus.phase != .idle
    }

    private func ensureProcessingOperationActive(_ operationID: UUID) throws {
        try Task.checkCancellation()
        guard activeProcessingOperationID == operationID else {
            throw CancellationError()
        }
    }

    private func finishProcessingOperation(_ operationID: UUID) {
        guard activeProcessingOperationID == operationID else { return }
        isProcessingRecording = false
        recordingProcessingTask = nil
        activeProcessingOperationID = nil
    }

    private func startRecording() {
        // Without a key the request would fail after the user finished speaking. Send them to
        // setup instead of recording audio that can't be transcribed.
        guard appSettings.canDictate else {
            showOnboarding()
            return
        }
        isStartingRecording = true
        let startedAt = DispatchTime.now().uptimeNanoseconds
        let inputDeviceUID = microphoneStore.resolvedDeviceUID()
        // A warm queue is already running. Claim its pre-roll before AppKit draws the
        // indicator. Keep potentially blocking device starts behind the first UI update.
        if recorder.isWarm(for: inputDeviceUID) {
            beginRecordingCapture(startedAt: startedAt, inputDeviceUID: inputDeviceUID, showAfterStart: true)
            if recordingStatus.phase == .recording { updateRecordingTargetApp() }
            return
        }

        prepareRecordingUIAndContext()
        let runID = recordingStatus.recordingRunID
        lastMicStartMs = nil
        lastMicStartPath = nil
        lastLiveStartMs = nil

        // Kick off cold/prepared AudioQueue creation and start immediately off the main
        // thread so Bluetooth SCO negotiation begins at t=0 concurrently with indicator UI.
        let dispatched = recorder.startAuthorizedOffMainThread(
            inputDeviceUID: inputDeviceUID,
            startedAt: startedAt
        ) { [weak self] result in
            guard let self else { return }
            guard self.isStartingRecording, self.recordingStatus.recordingRunID == runID else {
                if case .success = result {
                    self.recorder.cancel()
                }
                return
            }
            switch result {
            case .success:
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
                self.lastMicStartMs = (elapsed * 10).rounded() / 10
                self.lastMicStartPath = self.recorder.lastStartPath
                print("[Lora Voice] Microphone capture started in \(Int(elapsed))ms after recording request")
                self.startLiveTranscriptionIfPossible(recordingStartedAt: startedAt)
                self.recordingStatus.microphoneName = self.microphoneStore.cachedDeviceName(forUID: inputDeviceUID)
                self.outputVolume.prepareDuck()
                self.inputVolume.boost()
                self.soundEffects.playStart { [weak self] in
                    self?.outputVolume.commitDuck()
                }
                self.isStartingRecording = false
                if self.recordingStatus.recordingRunID == runID, self.recordingStatus.phase == .recording {
                    self.updateRecordingTargetApp()
                }
            case .failure(let error):
                self.isStartingRecording = false
                self.handleRecordingStartFailure(error, hideIndicator: true)
            }
        }

        if !dispatched {
            beginRecordingCapture(startedAt: startedAt, inputDeviceUID: inputDeviceUID)
            if recordingStatus.recordingRunID == runID, recordingStatus.phase == .recording {
                updateRecordingTargetApp()
            }
        }
    }

    private func beginRecordingCapture(startedAt: UInt64, inputDeviceUID: String?, showAfterStart: Bool = false) {
        lastMicStartMs = nil
        lastMicStartPath = nil
        lastLiveStartMs = nil
        let startedImmediately: Bool
        do {
            startedImmediately = try recorder.startIfAuthorized(inputDeviceUID: inputDeviceUID, startedAt: startedAt)
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
            if showAfterStart { prepareRecordingUIAndContext() }
            if startedImmediately {
                lastMicStartMs = (elapsed * 10).rounded() / 10
                lastMicStartPath = recorder.lastStartPath
                print("[Lora Voice] Microphone capture started in \(Int(elapsed))ms after recording request")
                startLiveTranscriptionIfPossible(recordingStartedAt: startedAt)
            }
        } catch {
            isStartingRecording = false
            handleRecordingStartFailure(error, hideIndicator: !showAfterStart)
            return
        }

        recordingStatus.microphoneName = microphoneStore.cachedDeviceName(forUID: inputDeviceUID)

        // Start reading the current system volume now, concurrently with the cue.
        outputVolume.prepareDuck()

        // Raise the mic input volume to 100% for the recording; restored on stop. This happens
        // after the audio queue starts so a slow device-volume read can't clip the first words
        // after the hotkey; software auto gain still normalizes the opening chunk.
        inputVolume.boost()

        // The indicator is already visible and the mic is already capturing before this cue/volume
        // work runs. The sound player owns its own high-priority queue, and the system volume is
        // lowered the instant the cue's audio actually finishes playing.
        soundEffects.playStart { [weak self] in
            self?.outputVolume.commitDuck()
        }

        guard !startedImmediately else {
            isStartingRecording = false
            return
        }

        let runID = recordingStatus.recordingRunID
        Task { @MainActor in
            defer { isStartingRecording = false }

            do {
                try await recorder.requestMicrophoneAccessIfNeeded()
                // Escape may have canceled while the permission prompt was up.
                guard isStartingRecording, recordingStatus.recordingRunID == runID else { return }
                try await recorder.start(inputDeviceUID: inputDeviceUID)
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - startedAt) / 1_000_000
                lastMicStartMs = (elapsed * 10).rounded() / 10
                lastMicStartPath = recorder.lastStartPath
                print("[Lora Voice] Microphone capture started in \(Int(elapsed))ms after recording request")
                startLiveTranscriptionIfPossible(recordingStartedAt: startedAt)
            } catch {
                handleRecordingStartFailure(error, hideIndicator: true)
            }
        }
    }

    private func prepareRecordingUIAndContext() {
        recordingStatus.modelName = transcriptionModelName
        recordingStatus.microphoneName = ""
        recordingStatus.targetAppName = ""
        recordingStatus.targetAppBundleID = ""
        recordingStatus.beginRecordingRun()

        indicator.show()
        updateMenuBarIcon(isRecording: true)
        armEscapeHotKey()
        liveStartGeneration += 1
        startFocusCapture()
    }

    /// Grabs Escape for the length of the dictation. A dictation can end down many paths
    /// (paste, silence, errors, cancel), so a light timer releases it once nothing is active
    /// rather than relying on every path to remember — Escape must never stay grabbed.
    private func armEscapeHotKey() {
        escapeHotKey.register()
        guard escapeHotKeyReleaseTimer == nil else { return }
        escapeHotKeyReleaseTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.hasActiveDictationOperation else { return }
                self.disarmEscapeHotKey()
            }
        }
    }

    private func disarmEscapeHotKey() {
        escapeHotKeyReleaseTimer?.invalidate()
        escapeHotKeyReleaseTimer = nil
        escapeHotKey.unregister()
    }

    private func handleRecordingStartFailure(_ error: Error, hideIndicator: Bool) {
        if hideIndicator {
            indicator.hide()
        }
        updateMenuBarIcon(isRecording: false)
        outputVolume.restoreInstant()
        inputVolume.restoreAfterRecording()
        showAlert(title: "Recording failed", message: error.localizedDescription)
    }

    private func updateRecordingTargetApp() {
        guard let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else {
            recordingStatus.targetAppName = ""
            recordingStatus.targetAppBundleID = ""
            return
        }

        recordingStatus.targetAppName = app.localizedName ?? ""
        recordingStatus.targetAppBundleID = app.bundleIdentifier ?? ""
    }

    /// Streams mic audio into the transcriber while the user is still speaking, so stopping
    /// only flushes the tail (superwhisper-style instant results). Only when the streaming
    /// engine is already loaded — a cold model falls back to the normal batch path.
    private var isLiveTranscribing = false
    private var liveAudioDrain: LiveAudioDrain?
    /// Per-recording start timings captured at recording start and attached to history diagnostics.
    private var lastMicStartMs: Double?
    private var lastMicStartPath: String?
    private var lastLiveStartMs: Double?

    private func startLiveTranscriptionIfPossible(recordingStartedAt: UInt64) {
        guard transcriber.supportsLiveStreaming, transcriber.isReady, recorder.isRecording else {
            recorder.endLiveSampleDelivery()
            return
        }

        let transcriber = self.transcriber
        let sampleRate = recorder.sampleRate

        // Show the streamed transcript live in the recording window as the user speaks.
        let generation = liveStartGeneration
        transcriber.setLiveTranscriptHandler { [weak self] text in
            guard let self, generation == self.liveStartGeneration else { return }
            self.indicator.showCaption(text)
        }

        // With nearby text on, the request's config must wait for the Accessibility read (up to
        // ~200 ms), so the async path below buffers audio meanwhile.
        let waitsForContext = appSettings.useNearbyText
        if !waitsForContext { transcriber.dictationContext = DictationContext() }

        // Fast path: engines like AssemblyAI Dictation open their live upload session
        // synchronously without awaiting a WebSocket handshake. Starting immediately avoids
        // an extra MainActor Task hop and ensures short recordings never miss the live path.
        if !waitsForContext {
            do {
                if try transcriber.beginLiveTranscriptionImmediately() {
                    let audioDrain = LiveAudioDrain { samples in
                        transcriber.appendLiveAudio(samples, sampleRate: sampleRate)
                    }
                    liveAudioDrain = audioDrain
                    recorder.beginLiveSampleDelivery { samples in audioDrain.yield(samples) }
                    isLiveTranscribing = true
                    let liveElapsed = Double(DispatchTime.now().uptimeNanoseconds - recordingStartedAt) / 1_000_000
                    lastLiveStartMs = (liveElapsed * 10).rounded() / 10
                    return
                }
            } catch {
                recorder.endLiveSampleDelivery()
                print("[Lora Voice] Live transcription unavailable: \(error.localizedDescription)")
                return
            }
        }

        // Async path (WebSocket engines): tap the mic immediately and buffer chunks until
        // the engine's async handshake completes so the first words aren't lost.
        var pendingChunks: [[Float]] = []
        var engineReady = false
        let audioDrain = LiveAudioDrain { samples in
            if engineReady {
                transcriber.appendLiveAudio(samples, sampleRate: sampleRate)
            } else {
                pendingChunks.append(samples)
            }
        }
        liveAudioDrain = audioDrain
        recorder.beginLiveSampleDelivery { samples in audioDrain.yield(samples) }

        Task { @MainActor in
            do {
                if waitsForContext {
                    let context = await dictationContext()
                    guard generation == liveStartGeneration, transcriber === self.transcriber else { return }
                    transcriber.dictationContext = context
                }
                try await transcriber.beginLiveTranscription()
                // Recording may have stopped during the async begin — don't attach late, but DO
                // close the session that just finished opening. Leaving it open leaks it against
                // the provider's concurrent-session limit, which then knocks the NEXT recording
                // off the live path too (a quick recording cascades into several slow ones).
                // Cancel closes gracefully in the background and sets the engine's closingTask,
                // so the next recording serializes on it as usual.
                guard recorder.isRecording, transcriber === self.transcriber, generation == self.liveStartGeneration else {
                    recorder.endLiveSampleDelivery()
                    audioDrain.cancel()
                    if self.liveAudioDrain === audioDrain { self.liveAudioDrain = nil }
                    await transcriber.cancelLiveTranscription()
                    return
                }
                for chunk in pendingChunks {
                    transcriber.appendLiveAudio(chunk, sampleRate: sampleRate)
                }
                pendingChunks.removeAll()
                engineReady = true
                isLiveTranscribing = true
                let liveElapsed = Double(DispatchTime.now().uptimeNanoseconds - recordingStartedAt) / 1_000_000
                self.lastLiveStartMs = (liveElapsed * 10).rounded() / 10
            } catch {
                recorder.endLiveSampleDelivery()
                audioDrain.cancel()
                if self.liveAudioDrain === audioDrain { self.liveAudioDrain = nil }
                print("[Lora Voice] Live transcription unavailable: \(error.localizedDescription)")
            }
        }
    }

    private func stopRecording() {
        // Captured synchronously at key-release so "Total to paste" reflects the real felt
        // latency — including the recording tail and the recorder teardown that happen
        // before transcription even starts, not just the transcribe→paste window.
        let stopRequestedAt = Date()
        indicator.showCaption("")
        let tailStart = ContinuousClock.now
        let micStartMs = lastMicStartMs
        let micStartPath = lastMicStartPath
        let liveStartMs = lastLiveStartMs
        // Pre-capture the clipboard off `@MainActor` now so it overlaps completely with the
        // tail wait and network round trip instead of stalling right before Cmd+V.
        clipboardPaster.prepareSnapshot()
        liveStartGeneration += 1
        let operationID = UUID()
        activeProcessingOperationID = operationID
        recordingProcessingTask = Task { @MainActor in
            guard activeProcessingOperationID == operationID else { return }

            isProcessingRecording = true
            // Keep the operation active through error handling and its feedback cue.
            defer { finishProcessingOperation(operationID) }
            let cueSet = appSettings.soundEffectSet
            do {

                let tailSettingMs = appSettings.recordingTailMilliseconds
                let waitMs = RecordingTail.waitMilliseconds(
                    setting: tailSettingMs,
                    trailingSilence: recorder.trailingSilenceMilliseconds,
                    isBluetooth: recorder.isCurrentCaptureBluetooth
                )
                if waitMs > 0 {
                    try await Task.sleep(until: tailStart + .milliseconds(waitMs), tolerance: .zero, clock: .continuous)
                }
                let tailActualMs = Self.roundTenths(Date().timeIntervalSince(stopRequestedAt) * 1000)
                try ensureProcessingOperationActive(operationID)

                let transcriptionStart = Date()
                let wasLive = isLiveTranscribing
                if !wasLive, transcriber.supportsLiveStreaming {
                    // Not an error, but worth surfacing: the recording ended before the live
                    // session finished setting up (or live start failed), so this clip takes
                    // the slower batch path.
                    print("[Lora Voice] Live session wasn't ready before stop; transcribing via batch")
                }
                isLiveTranscribing = false
                let transcriber = self.transcriber
                // Seal capture first: this synchronizes with CoreAudio's final callback without yet
                // doing the slower queue teardown. Drain those frames before Finalize so none can be
                // queued behind (and rejected by) the provider flush.
                let drainStart = Date()
                recorder.sealCaptureForLiveTranscription()
                if let liveAudioDrain {
                    await liveAudioDrain.finish()
                    self.liveAudioDrain = nil
                }
                let drainMs = Self.roundTenths(Date().timeIntervalSince(drainStart) * 1000)
                let liveFlushTask: Task<String, Error>? = wasLive
                    ? Task { @MainActor in try await transcriber.finishLiveTranscription() }
                    : nil
                // Let the flush task run through its control-message sends to the network await,
                // then overlap that round trip with AudioQueue stop/disposal and local audio setup.
                if liveFlushTask != nil { await Task.yield() }
                let recorderStopStart = Date()
                let recording = try recorder.stop(keepWarmFor: appSettings.microphoneWarmDuration.timeInterval)
                let captureDiagnostics = recorder.lastCaptureDiagnostics
                let recorderStopMs = Self.roundTenths(Date().timeIntervalSince(recorderStopStart) * 1000)
                try ensureProcessingOperationActive(operationID)
                let fileURL = recording.fileURL
                updateMenuBarIcon(isRecording: false)
                outputVolume.restoreAfterRecording()
                inputVolume.restoreAfterRecording()

                // Both Lora sets separate release from slow completion. Restore output in
                // parallel with transcription so the cue never delays the paste.
                let releaseCue: Task<ContinuousClock.Instant?, Never>? = cueSet.playsOnRelease
                    ? Task { @MainActor in
                        await waitForVolumeRestore()
                        guard !Task.isCancelled else { return nil }
                        soundEffects.playCue(.stop, set: cueSet)
                        return .now
                    } : nil
                defer { releaseCue?.cancel() }

                let audioDuration = recording.duration
                let transcriptionModelName = self.transcriptionModelName
                print("[Lora Voice] Stop overhead alongside transcription: \(Int(Date().timeIntervalSince(stopRequestedAt) * 1000))ms (tail setting \(tailSettingMs)ms)")

                // If the engine still needs setup, show "Preparing model…" while it runs
                // so the indicator doesn't look frozen, then switch to "Transcribing…".
                if !transcriber.isReady {
                    recordingStatus.phase = .preparingModel
                    try await transcriber.prewarm()
                    try ensureProcessingOperationActive(operationID)
                }
                recordingStatus.phase = .transcribing
                try ensureProcessingOperationActive(operationID)

                var modelTranscript: String?
                var usedLiveTranscript = false
                if let liveFlushTask {
                    // The audio was already transcribed while recording — just flush the tail.
                    // Any failure (or an empty result, e.g. a chunk got dropped) falls back to
                    // batch-transcribing the full clip below.
                    do {
                        let liveText = try await liveFlushTask.value
                        try ensureProcessingOperationActive(operationID)
                        if !liveText.isEmpty {
                            modelTranscript = liveText
                            usedLiveTranscript = true
                        } else {
                            print("[Lora Voice] Live transcription returned empty text; falling back to batch")
                        }
                    } catch {
                        if error is CancellationError || Task.isCancelled { throw error }
                        print("[Lora Voice] Live transcription flush failed, falling back to batch: \(error.localizedDescription)")
                    }
                }
                if modelTranscript == nil {
                    // The live request never opened, so its hint wasn't set; a failed live
                    // request keeps the one it was sent with.
                    if !wasLive {
                        transcriber.dictationContext = appSettings.useNearbyText ? await dictationContext() : DictationContext()
                        try ensureProcessingOperationActive(operationID)
                    }
                    modelTranscript = try await transcriber.transcribe(recording)
                    try ensureProcessingOperationActive(operationID)
                }
                let providerDiagnostics = transcriber.lastTranscriptionDiagnostics
                let resolvedModelTranscript = modelTranscript ?? ""
                let localTextStart = Date()
                // Keep the deterministic number/unit normalizer available for easy restoration,
                // but preserve the provider's number and unit formatting for now.
                let correctedTranscript = VocabularyCorrector.correct(
                    resolvedModelTranscript,
                    vocabulary: appSettings.activeVocabulary
                )
                // let normalizedTranscript = NumberUnitNormalizer.normalize(correctedTranscript)
                let transcript = TextReplacer.apply(
                    correctedTranscript,
                    replacements: appSettings.textReplacements
                )
                let localTextMs = Self.roundTenths(Date().timeIntervalSince(localTextStart) * 1000)
                let transcriptionDuration = Date().timeIntervalSince(transcriptionStart)

                // Preserve AssemblyAI's structure and apply local cleanup once.
                let finalTranscript = BasicTranscriptProcessor.clean(transcript)
                let postProcessingStatus: PostProcessingStatus = (finalTranscript == transcript) ? .notRun : .basicCleaned
                try ensureProcessingOperationActive(operationID)

                if transcript.isEmpty {
                    appSettings.lastTranscript = finalTranscript
                    appSettings.lastRawTranscript = resolvedModelTranscript
                    appSettings.lastRecordingPath = fileURL.path
                    appSettings.lastTranscriptionMilliseconds = Self.milliseconds(transcriptionDuration)
                    appSettings.lastTotalToPasteMilliseconds = nil
                    // Nothing was said (or only silence) — just stop quietly, no alert.
                    indicator.hide()
                    prewarmRecorderIfAuthorized()
                    return
                }

                // Hide and paste before saving metadata so UserDefaults disk work cannot
                // create a visible pause after transcription finishes.
                try ensureProcessingOperationActive(operationID)
                let clipboardWaitStart = Date()
                await clipboardPaster.awaitPreparedSnapshotIfNeeded()
                let clipboardWaitMs = Self.roundTenths(Date().timeIntervalSince(clipboardWaitStart) * 1000)
                try ensureProcessingOperationActive(operationID)
                // Fit the text to what's before the cursor (space, first letter's case). The
                // read finished during recording, so this almost never waits.
                var pastedText = finalTranscript
                var typeLeadingSpace = false
                var nearby = focusSnapshot
                if nearby == nil, appSettings.contextAwarePaste { nearby = await focusCapture?.value }
                try ensureProcessingOperationActive(operationID)
                let editor = continuationEditor
                let keys = hotKeyManager?.externalKeyCount
                if appSettings.contextAwarePaste, let snapshot = nearby, !snapshot.isSecure {
                    let vocabulary = appSettings.activeVocabulary
                    var before = snapshot.localPrompt ?? snapshot.textBeforeCursor
                    if before?.isEmpty != false, let editor, let keys {
                        before = editorContinuation?.context(processID: editor, keyCount: keys,
                            clickCount: clickCount, now: ProcessInfo.processInfo.systemUptime)
                    }
                    pastedText = ContextAwarePaste.adjust(finalTranscript, before: before) {
                        NameAwareCase.lowercasingFirstWord($0, vocabulary: vocabulary)
                    }
                    typeLeadingSpace = snapshot.isBrowserAddressBar
                }
                DispatchQueue.main.async { [indicator] in
                    indicator.hide()
                }
                // Keep the pasted casing for history and replay, but omit the separator
                // inserted for the original cursor position.
                let historyText = pastedText.trimmingCharacters(in: .whitespaces)
                let pasteResult = pasteTranscript(pastedText, typeLeadingSpace: typeLeadingSpace)
                let pasteDuration = pasteResult ?? 0
                editorContinuation = nil
                if pasteResult != nil, nearby?.isSecure == false, let editor, let keys, let last = pastedText.last {
                    editorContinuation = PasteContinuation(last: last, processID: editor, keyCount: keys,
                        clickCount: clickCount, now: ProcessInfo.processInfo.systemUptime)
                }
                let clipboardSnapshotHit = clipboardPaster.lastPasteUsedPreparedSnapshot
                let totalToPasteDuration = Date().timeIntervalSince(stopRequestedAt)
                finishProcessingOperation(operationID)
                lastToggleDate = nil
                // Kick off recorder prewarm asynchronously right away so rapid consecutive
                // dictations don't wait behind the stop cue or volume restore fade.
                prewarmRecorderIfAuthorized()
                // Remembered (in memory only) as a hint for the next dictations, never from a
                // password field.
                if appSettings.useNearbyText, nearby?.isSecure != true {
                    recentDictations.add(historyText)
                }
                if let releaseCue {
                    if let released = await releaseCue.value, pasteResult != nil,
                       released.duration(to: .now) >= .seconds(2) {
                        soundEffects.playCue(.done, set: cueSet)
                    }
                } else {
                    await waitForVolumeRestore()
                    soundEffects.playCue(.stop, set: cueSet)
                }
                logTranscription(
                    audioDuration: audioDuration,
                    transcriptionDuration: transcriptionDuration,
                    transcript: transcript,
                    modelName: transcriptionModelName,
                    wasLive: usedLiveTranscript
                )

                let diagnostics = DictationDiagnostics(
                    micStartMs: micStartMs,
                    micStartPath: micStartPath,
                    isBluetoothMic: captureDiagnostics?.isBluetooth,
                    firstAudioMs: captureDiagnostics?.firstAudioMs,
                    leadingZeroMs: captureDiagnostics?.leadingZeroMs,
                    watchdogRebuilds: captureDiagnostics?.watchdogRebuilds,
                    liveStartMs: liveStartMs,
                    tailSettingMs: tailSettingMs,
                    tailActualMs: tailActualMs,
                    drainMs: drainMs,
                    recorderStopMs: recorderStopMs,
                    wasLive: usedLiveTranscript,
                    provider: providerDiagnostics,
                    localTextMs: localTextMs,
                    clipboardWaitMs: clipboardWaitMs,
                    clipboardSnapshotHit: clipboardSnapshotHit,
                    pasteMs: Self.roundTenths(pasteDuration * 1000)
                )

                // Batch stats + history persistence (menu charts rebuild lazily in `menuWillOpen`).
                appSettings.recordCompletedDictation(
                    audioDuration: audioDuration,
                    item: TranscriptHistoryItem(
                        transcript: historyText,
                        // AssemblyAI's output, so history shows what came back from the provider
                        // vs the final text after vocabulary, replacements, and local cleanup.
                        rawTranscript: resolvedModelTranscript,
                        modelName: transcriptionModelName,
                        postProcessingStatus: postProcessingStatus,
                        recordingPath: fileURL.path,
                        transcriptionMilliseconds: Self.milliseconds(transcriptionDuration),
                        totalToPasteMilliseconds: Self.milliseconds(totalToPasteDuration),
                        audioDurationSeconds: audioDuration,
                        diagnostics: diagnostics
                    )
                )
                print("[Lora Voice] Final output paste time: \(Self.formatMilliseconds(pasteDuration))")
                print("[Lora Voice] Total to paste final output: \(Self.formatMilliseconds(totalToPasteDuration))")
            } catch {
                // If recorder teardown failed before the drain barrier ran, close both sides so a
                // stale capture bridge or provider socket cannot leak into the next recording.
                if let liveAudioDrain {
                    liveAudioDrain.cancel()
                    self.liveAudioDrain = nil
                    await transcriber.cancelLiveTranscription()
                }
                if error is CancellationError || Task.isCancelled || activeProcessingOperationID != operationID {
                    print("[Lora Voice] Dictation operation canceled")
                    return
                }

                indicator.hide()
                updateMenuBarIcon(isRecording: false)
                outputVolume.restoreAfterRecording()
                inputVolume.restoreAfterRecording()
                prewarmRecorderIfAuthorized()
                // An empty capture (ultra-quick press/release, or no mic input yet) isn't
                // worth an alert — like a silent recording, just stop quietly.
                if case LoraVoiceError.noAudioCaptured = error {
                    print("[Lora Voice] No audio captured — stopping quietly")
                    return
                }
                if cueSet.resource(.error) != nil {
                    await waitForVolumeRestore()
                    guard activeProcessingOperationID == operationID else { return }
                    soundEffects.playCue(.error, set: cueSet)
                }
                showAlert(title: "Transcription failed", message: error.localizedDescription)
            }
        }
    }

    // MARK: - Text before the cursor

    /// Reads the focused field in the background; the mic is already starting, so this never
    /// delays the first word. Nothing is read when both nearby text and context-aware paste are off.
    private func startFocusCapture() {
        if !appSettings.useNearbyText { recentDictations.removeAll() }
        focusSnapshot = nil
        focusCaptureID += 1
        guard appSettings.useNearbyText || appSettings.contextAwarePaste else {
            focusCapture = nil
            return
        }
        let limit = STTPrompt.maxTextBeforeCursor
        let checkAddressBar = appSettings.contextAwarePaste
        let capture = Task.detached(priority: .userInitiated) {
            FocusedText.capture(maxCharacters: limit, checkBrowserAddressBar: checkAddressBar)
        }
        focusCapture = capture
        let id = focusCaptureID
        Task { @MainActor [weak self] in
            let snapshot = await capture.value
            guard let self, self.focusCaptureID == id else { return }
            self.focusSnapshot = snapshot
        }
    }

    /// The hint for this dictation. Waits at most ~200 ms for the Accessibility read, so a slow
    /// app only costs the hint, not the dictation.
    private func dictationContext() async -> DictationContext {
        guard appSettings.useNearbyText, let capture = focusCapture else { return DictationContext() }
        let snapshot = await withTaskGroup(of: FocusedText.Snapshot?.self) { group in
            group.addTask { await capture.value }
            group.addTask {
                try? await Task.sleep(nanoseconds: 200_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        guard let snapshot else {
            print("[Lora Voice] Nearby text: the focused app didn't answer in time; skipped")
            return DictationContext(recentDictations: recentDictations.current())
        }
        // A password field: send nothing from this moment, not even earlier dictations.
        if snapshot.isSecure {
            print("[Lora Voice] Nearby text: password field; nothing sent")
            return DictationContext()
        }
        let context = DictationContext(recentDictations: recentDictations.current(), textBeforeCursor: snapshot.textBeforeCursor)
        // Counts only: the text itself is private and never logged.
        print("[Lora Voice] Nearby text: \(context.textBeforeCursor?.count ?? 0) chars before cursor, \(context.recentDictations.count) recent dictations")
        return context
    }

    private func cancelRecording() {
        guard hasActiveDictationOperation else {
            return
        }

        let shouldStopTranscriber: Bool = {
            if isProcessingRecording || recordingProcessingTask != nil { return true }
            switch recordingStatus.phase {
            case .preparingModel, .transcribing:
                return true
            case .idle, .recording:
                return false
            }
        }()

        activeProcessingOperationID = nil
        liveStartGeneration += 1
        recordingProcessingTask?.cancel()
        recordingProcessingTask = nil
        isProcessingRecording = false
        isStartingRecording = false
        pushToTalkActive = false
        lastToggleDate = nil
        liveAudioDrain?.cancel()
        liveAudioDrain = nil

        recorder.cancel()
        if isLiveTranscribing {
            isLiveTranscribing = false
            let transcriber = self.transcriber
            Task { @MainActor in await transcriber.cancelLiveTranscription() }
        }
        if shouldStopTranscriber {
            transcriber.stop()
        }
        indicator.hide()
        updateMenuBarIcon(isRecording: false)
        // Recover the volume gradually, same as a normal stop, so canceling doesn't pop —
        // and only play the stop cue once the restore is done, otherwise the cue starts
        // at the ducked (possibly muted) volume and sounds cut off.
        outputVolume.restoreAfterRecording()
        inputVolume.restoreAfterRecording()
        Task { @MainActor in
            await waitForVolumeRestore()
            soundEffects.playCue(.cancel, set: appSettings.soundEffectSet)
        }
        prewarmRecorderIfAuthorized()
        disarmEscapeHotKey()
        print(shouldStopTranscriber ? "[Lora Voice] Dictation force-stopped" : "[Lora Voice] Recording canceled")
    }

    /// Waits for the ducked system volume to finish restoring, but never longer than the
    /// cap — by then the fade's first step (~70% of the original volume) has applied, so
    /// the stop cue is audible without feeling delayed. No-op when ducking is off.
    private func waitForVolumeRestore(maxMilliseconds: UInt64 = 250) async {
        guard appSettings.systemAudioWhileRecording != .off else { return }
        await withTaskGroup(of: Void.self) { group in
            group.addTask { @MainActor in await self.outputVolume.waitForPendingOperations() }
            group.addTask { try? await Task.sleep(nanoseconds: maxMilliseconds * 1_000_000) }
            await group.next()
            group.cancelAll()
        }
    }

    private func pasteTranscriptIntoTargetApp() {
        _ = pasteTranscript(appSettings.lastTranscript)
    }

    @discardableResult
    private func pasteTranscript(_ text: String?, typeLeadingSpace: Bool = false) -> TimeInterval? {
        guard let text, !text.isEmpty else {
            return nil
        }

        let pasteStart = Date()
        guard clipboardPaster.paste(text, typeLeadingSpace: typeLeadingSpace) else {
            logPasteEvent("Pasteboard preparation failed", since: pasteStart, text: text)
            return nil
        }
        let pasteDuration = Date().timeIntervalSince(pasteStart)
        logPasteEvent("Paste shortcut sent", since: pasteStart, text: text)

        return pasteDuration
    }

    private func logTranscription(audioDuration: TimeInterval, transcriptionDuration: TimeInterval, transcript: String, modelName: String, wasLive: Bool) {
        print("""

        [Lora Voice]
        Model: \(modelName)\(wasLive ? " (live)" : "")
        Audio duration: \(Self.formatSeconds(audioDuration))
        Transcription time: \(Self.formatMilliseconds(transcriptionDuration))
        Transcript:
        \(transcript.isEmpty ? "(empty)" : transcript)
        """)
    }

    private func logPasteEvent(_ event: String, since startDate: Date, text: String) {
        print("[Lora Voice] \(event): \(Self.formatMilliseconds(Date().timeIntervalSince(startDate))) (\(text.count) chars)")
    }

    private static func formatSeconds(_ seconds: TimeInterval) -> String {
        String(format: "%.2fs", seconds)
    }

    private static func formatMilliseconds(_ seconds: TimeInterval) -> String {
        "\(milliseconds(seconds))ms"
    }

    private static func milliseconds(_ seconds: TimeInterval) -> Int {
        Int((seconds * 1000).rounded())
    }

    private static func roundTenths(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    @objc private func pasteLastTranscript() {
        pasteTranscript(appSettings.lastTranscript)
    }

    private func microphoneMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Microphone", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        item.submenu = submenu
        microphoneSubmenu = submenu
        populateMicrophoneSubmenu(submenu)
        return item
    }

    /// Rebuilds the Microphone submenu from current state so the active-device checkmark stays
    /// correct when the mic is changed from anywhere.
    private func populateMicrophoneSubmenu(_ submenu: NSMenu) {
        submenu.removeAllItems()

        let connected = microphoneStore.syncKnownDevices()
        let groups = microphoneStore.priorityGroups(connectedDevices: connected)
        let resolvedUID = microphoneStore.resolvedDeviceUID(connectedDevices: connected)

        let systemDefaultItem = menuItem(title: "Use System Default", action: #selector(selectMicrophone(_:)))
        systemDefaultItem.representedObject = defaultMicrophoneMenuValue
        systemDefaultItem.state = microphoneStore.useSystemDefault ? .on : .off
        submenu.addItem(systemDefaultItem)
        submenu.addItem(.separator())

        if groups.isEmpty {
            let emptyItem = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
            emptyItem.isEnabled = false
            submenu.addItem(emptyItem)
        } else {
            for group in groups {
                let mic = group.displayed
                let isConnected = group.isConnected
                let title = isConnected ? mic.name : "\(mic.name) (disconnected)"
                let deviceItem = menuItem(title: title, action: #selector(selectMicrophone(_:)))
                deviceItem.representedObject = mic.uid
                // Checkmark the device actually in use right now (when not on system default).
                deviceItem.state = (!microphoneStore.useSystemDefault && mic.uid == resolvedUID) ? .on : .off
                deviceItem.isEnabled = isConnected
                submenu.addItem(deviceItem)
            }
        }

        submenu.addItem(.separator())
        let reorderHint = NSMenuItem(title: "Reorder priority in Settings", action: nil, keyEquivalent: "")
        reorderHint.isEnabled = false
        submenu.addItem(reorderHint)
    }

    private func formatDictationDuration(_ seconds: Double) -> String {
        if seconds < 1 {
            return "0 min"
        } else if seconds < 3600 {
            return "\(Int((seconds / 60).rounded())) min"
        } else {
            return String(format: "%.1f hr", seconds / 3600)
        }
    }

    private func dictationTimeMenuView() -> NSView {
        let usage = appSettings.dictationUsage()
        let bars = appSettings.dictationStatsLast7Days().map {
            MenuChartBar(date: $0.date, value: $0.seconds, formattedValue: formatDictationDuration($0.seconds))
        }
        return Self.metricMenuItemContainer(MenuMetricSectionView(
            header: "Dictation Time",
            todayValue: formatDictationDuration(usage.today),
            todayDetail: "recorded today",
            last30DaysValue: formatDictationDuration(usage.month),
            last30DaysDetail: "last 30 days",
            weekly: bars
        ))
    }

    private func dictationCountMenuView() -> NSView {
        let counts = appSettings.dictationCounts()
        let bars = appSettings.dictationStatsLast7Days().map {
            MenuChartBar(date: $0.date, value: Double($0.count), formattedValue: "\($0.count) " + ($0.count == 1 ? "dictation" : "dictations"))
        }
        return Self.metricMenuItemContainer(MenuMetricSectionView(
            header: "Dictations",
            todayValue: "\(counts.today)",
            todayDetail: counts.today == 1 ? "dictation" : "dictations",
            last30DaysValue: "\(counts.month)",
            last30DaysDetail: counts.month == 1 ? "dictation" : "dictations",
            weekly: bars
        ))
    }

    /// Wraps a SwiftUI metric view for use as an `NSMenuItem.view`. AppKit paints the blue
    /// selection highlight *behind* a view-based item's view, and our SwiftUI content is mostly
    /// transparent — so a stray highlight (e.g. when a submenu parent like Model is highlighted)
    /// bleeds through. Backing the row with the menu's own material covers that highlight and keeps
    /// these read-only rows looking like plain menu background. Hit testing is also disabled so the
    /// rows never capture the menu's mouse tracking.
    private static func metricMenuItemContainer<Content: View>(_ root: Content) -> NSView {
        let frame = NSRect(x: 0, y: 0, width: 260, height: 170)
        // Transparent container — no own background. The menu paints its own material behind every
        // item; adding a second NSVisualEffectView here stacked an extra blur that read lighter than
        // the native rows below. Staying clear lets the menu's background show through so the stats
        // rows match the rest of the menu exactly. (These rows are view-only with no action, so they
        // never get a selection highlight that would need masking.)
        let container = NonInteractiveMenuItemView(frame: frame)
        let hosting = NSHostingView(rootView: root)
        hosting.frame = frame
        hosting.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        return container
    }

    func menuWillOpen(_ menu: NSMenu) {
        refreshUpdateAvailableItem()
        UpdateChecker.shared.checkIfDue()
        dictationTimeItem?.view = dictationTimeMenuView()
        dictationCountItem?.view = dictationCountMenuView()
        // Rebuild the microphone submenu once, while the main menu opens and the submenu isn't
        // displayed yet — so its checkmarks/device list reflect the latest settings without
        // tearing items out from under the submenu's mouse tracking mid-navigation (which would
        // drop the highlight on the parent item). Only the main menu has this delegate.
        if let microphoneSubmenu {
            populateMicrophoneSubmenu(microphoneSubmenu)
        }
    }

    private func soundEffectMenuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Sound Effect", action: nil, keyEquivalent: "")
        let submenu = NSMenu()

        for set in SoundEffectSet.allCases {
            let setItem = menuItem(title: set.displayName, action: #selector(selectSoundEffect(_:)))
            setItem.representedObject = set.rawValue
            setItem.state = appSettings.soundEffectSet == set ? .on : .off
            submenu.addItem(setItem)
        }

        submenu.addItem(.separator())

        let volumeLabel = NSMenuItem(title: "Volume", action: nil, keyEquivalent: "")
        volumeLabel.isEnabled = false
        submenu.addItem(volumeLabel)
        submenu.addItem(soundVolumeSliderMenuItem())

        item.submenu = submenu
        return item
    }

    /// A menu row hosting a live volume slider (0–200%).
    private func soundVolumeSliderMenuItem() -> NSMenuItem {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 28))

        let slider = NSSlider(value: appSettings.soundVolume,
                              minValue: 0,
                              maxValue: AppSettings.maxSoundVolume,
                              target: self,
                              action: #selector(soundVolumeChanged(_:)))
        slider.isContinuous = true
        slider.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(slider)

        NSLayoutConstraint.activate([
            slider.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 14),
            slider.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -14),
            slider.centerYAnchor.constraint(equalTo: container.centerYAnchor),
        ])

        let item = NSMenuItem()
        item.view = container
        return item
    }

    @objc private func selectSoundEffect(_ sender: NSMenuItem) {
        guard let rawValue = sender.representedObject as? Int,
              let set = SoundEffectSet(rawValue: rawValue) else {
            return
        }
        appSettings.soundEffectSet = set
        soundEffects.playStart()
        configureMenu()
    }

    @objc private func soundVolumeChanged(_ sender: NSSlider) {
        appSettings.soundVolume = sender.doubleValue
    }

    @objc private func selectMicrophone(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else {
            return
        }

        if value == defaultMicrophoneMenuValue {
            microphoneStore.useSystemDefault = true
        } else {
            // "Use this microphone": make it top priority and leave system-default mode.
            microphoneStore.prioritize(uid: value)
        }
    }

    private func observeMicrophoneSelectionChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(microphoneSelectionDidChange),
            name: MicrophoneStore.selectedDeviceDidChangeNotification,
            object: microphoneStore
        )
    }

    @objc private func microphoneSelectionDidChange() {
        recorder.invalidatePrewarm()
        prewarmRecorderIfAuthorized()
        // The Microphone submenu refreshes on next menu open (`menuWillOpen`); no rebuild here.
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettingsWindow()
        return true
    }

    @objc private func showSettingsWindow() {
        openSettings()
    }

    @objc private func showVocabularySettings() {
        openSettings(section: .vocabulary)
    }

    private func openSettings(section: SettingsSection? = nil) {
        if let settingsWindow {
            settingsWindow.deminiaturize(nil)
            settingsWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            if let section {
                NotificationCenter.default.post(
                    name: SettingsSection.navigateNotification,
                    object: nil,
                    userInfo: ["section": section.rawValue]
                )
            }
            return
        }

        let view = SettingsView(
            settings: appSettings,
            outputVolume: outputVolume,
            loginItemController: loginItemController,
            onShortcutChanged: { [weak self] in self?.hotKeyManager?.register() },
            onShortcutCapturingChanged: { [weak self] in self?.setShortcutCapture($0) },
            onAlwaysOnChanged: { [weak self] on in
                self?.indicator.setAlwaysOn(on)
            },
            onMicrophoneWarmDurationChanged: { [weak self] in
                self?.prewarmRecorderIfAuthorized()
            },
            onShowSetupGuide: { [weak self] in
                self?.showOnboarding()
            },
            initialSection: section ?? .home
        )
        // A hosting *controller* with toolbar/title bridging lets SwiftUI's `.navigationTitle`
        // and `.toolbar` populate the real window toolbar, like System Settings (title and
        // back/forward buttons in the titlebar, inset glass sidebar).
        let hostingController = NSHostingController(rootView: view)
        hostingController.sceneBridgingOptions = [.toolbars, .title]
        hostingController.sizingOptions = []
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 640), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = "Lora Voice Settings" // replaced by the bridged section title
        window.contentViewController = hostingController
        window.setContentSize(NSSize(width: 740, height: 640))
        window.minSize = NSSize(width: 680, height: 460)

        NSApp.setActivationPolicy(.regular)
        window.toolbarStyle = .unified
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow = window
    }

    // MARK: - Setup guide

    private func setShortcutCapture(_ capturing: Bool) {
        isCapturingShortcut = capturing
        hotKeyManager?.setEnabled(!capturing)
    }

    @objc private func showOnboardingMenuItem() {
        showOnboarding()
    }

    private func showOnboarding() {
        if let onboardingWindow {
            onboardingWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let view = OnboardingView(
            settings: appSettings,
            onShortcutChanged: { [weak self] in self?.hotKeyManager?.register() },
            onShortcutCapturingChanged: { [weak self] in self?.setShortcutCapture($0) },
            onFinish: { [weak self] in self?.finishOnboarding() }
        )
        let hostingView = NSHostingView(rootView: view)
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: hostingView.fittingSize),
            styleMask: [.titled, .closable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        NSApp.setActivationPolicy(.regular)
        window.title = "Set Up Lora Voice"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = hostingView
        window.center()
        window.makeKeyAndOrderFront(nil)
        // Don't open with a saved key selected in the field; let the user choose what to do.
        if appSettings.hasAssemblyAIApiKey {
            window.makeFirstResponder(nil)
        }
        NSApp.activate(ignoringOtherApps: true)
        onboardingWindow = window
    }

    private func finishOnboarding() {
        appSettings.hasCompletedOnboarding = true
        onboardingWindow?.close()
        // Permissions may have just been granted: install the shortcut tap and get the mic ready.
        hotKeyManager?.register()
        prewarmRecorderIfAuthorized()
        prewarmTranscriberIfPossible()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if window == settingsWindow {
            settingsWindow = nil
        } else if window == onboardingWindow {
            onboardingWindow = nil
            hotKeyManager?.register()
            prewarmRecorderIfAuthorized()
        } else {
            return
        }

        if settingsWindow == nil, onboardingWindow == nil {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @objc private func quit() {
        if let localEscapeMonitor {
            NSEvent.removeMonitor(localEscapeMonitor)
        }
        disarmEscapeHotKey()
        transcriber.stop()
        NSApp.terminate(nil)
    }

    private func installEscapeMonitor() {
        // Global Escape (any app focused) is handled by HotKeyManager's event tap, which can
        // swallow the key and retries once Accessibility is granted; `escapeHotKey` covers
        // password fields, where the tap can't see keys. This local monitor covers our own
        // windows, e.g. when the tap is paused while capturing a new shortcut.
        localEscapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == UInt16(kVK_Escape), self?.hasActiveDictationOperation == true else {
                return event
            }

            self?.cancelRecording()
            return nil
        }
    }

    /// Tears down the current transcriber and builds a fresh one, e.g. after the API key changes.
    private func rebuildTranscriber() {
        transcriber.stop()
        transcriber = makeTranscriber()
    }

    private func makeTranscriber() -> Transcribing {
        appSettings.offlineMode
            ? TinyASRTranscriber(settings: appSettings)
            : AssemblyAIDictationTranscriber(settings: appSettings)
    }

    private func prewarmTranscriberIfPossible() {
        Task { @MainActor in
            await prewarmTranscriber()
        }
    }

    private func prewarmTranscriber() async {
        do {
            let start = Date()
            try await transcriber.prewarm()
            print("[Lora Voice] \(transcriptionModelName) ready in \(Self.formatSeconds(Date().timeIntervalSince(start)))")
        } catch {
            print("[Lora Voice] Prewarm failed: \(error.localizedDescription)")
        }
    }

    private func prewarmIndicatorWindow() {
        _ = indicator
    }

    private func prewarmRecorderIfAuthorized() {
        recorder.prewarmIfAuthorized(
            inputDeviceUID: microphoneStore.resolvedDeviceUID(),
            warmDuration: appSettings.microphoneWarmDuration.timeInterval
        )
    }

    private func showAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.alertStyle = .informational
        alert.runModal()
    }
}

/// Backing view for the read-only dictation metric rows. Hit testing stays enabled so the SwiftUI
/// graph can receive hover events (to show a bar's value on hover); the rows carry no menu action,
/// so AppKit won't draw a selection highlight on them.
private final class NonInteractiveMenuItemView: NSView {}

private struct MenuMetricSectionView: View {
    let header: String
    let todayValue: String
    let todayDetail: String
    let last30DaysValue: String
    let last30DaysDetail: String
    let weekly: [MenuChartBar]

    @State private var hoveredBar: MenuChartBar?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(header)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary)

            HStack(spacing: 10) {
                metricColumn(title: "Today", value: todayValue, detail: todayDetail)
                metricColumn(title: "Last 30 days", value: last30DaysValue, detail: last30DaysDetail)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(hoveredBar.map { "\($0.weekday) · \($0.formattedValue)" } ?? "Last 7 days")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(hoveredBar == nil ? .secondary : .primary)
                MenuWeeklyChart(bars: weekly, hoveredBar: $hoveredBar)
                    .frame(height: 44)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(width: 260, height: 170)
        .background(Color(nsColor: .clear))
    }

    private func metricColumn(title: String, value: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.primary)
            Text(detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.10))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(Color.secondary.opacity(0.08), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// One bar in the menu bar's 7-day activity graph.
private struct MenuChartBar: Identifiable, Equatable {
    let date: Date
    let value: Double
    /// Human-readable value shown on hover (e.g. "3m 20s" or "5 dictations").
    let formattedValue: String

    var id: Date { date }
    var isToday: Bool { Calendar.current.isDateInToday(date) }
    var weekday: String { Self.weekdayFormatter.string(from: date) }

    private static let weekdayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("EEEEE")
        return formatter
    }()
}

/// A compact 7-bar weekly graph drawn below each menu metric section. Hand-rolled rather
/// than Swift Charts: a fixed week of bars with single-letter weekday labels is cheaper to
/// host in a menu, and Swift Charts collapses bars that share a categorical label (two days
/// can land on the same weekday letter). Heights scale to the busiest day; today is accented.
private struct MenuWeeklyChart: View {
    let bars: [MenuChartBar]
    @Binding var hoveredBar: MenuChartBar?

    private var maxValue: Double {
        max(bars.map(\.value).max() ?? 0, 1)
    }

    var body: some View {
        HStack(alignment: .bottom, spacing: 6) {
            ForEach(bars) { bar in
                VStack(spacing: 4) {
                    GeometryReader { geo in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            RoundedRectangle(cornerRadius: 2)
                                .fill(fill(for: bar))
                                .frame(height: barHeight(for: bar, in: geo.size.height))
                        }
                    }
                    Text(bar.weekday)
                        .font(.system(size: 9))
                        .foregroundStyle(bar.isToday ? Color.accentColor : .secondary)
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onHover { inside in
                    hoveredBar = inside ? bar : (hoveredBar == bar ? nil : hoveredBar)
                }
            }
        }
    }

    private func fill(for bar: MenuChartBar) -> Color {
        if hoveredBar == bar { return Color.accentColor }
        return bar.isToday ? Color.accentColor.opacity(0.7) : Color.secondary.opacity(0.35)
    }

    /// Scales each bar to the tallest day, keeping a 2pt stub for zero-activity days so the
    /// week always reads as a full row of bars.
    private func barHeight(for bar: MenuChartBar, in available: CGFloat) -> CGFloat {
        guard bar.value > 0 else { return 2 }
        return max(2, available * CGFloat(bar.value / maxValue))
    }
}
